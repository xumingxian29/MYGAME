// 验证 Service Worker 离线缓存：注册、预热、二次打开是否真的走缓存。
//
// 用法（先起 serve.py --cache 和 headless Edge 的 9222 端口）：
//   node dev/web_sw_check.mjs
//   URL=https://xumingxian29.github.io/MYGAME/index.html node dev/web_sw_check.mjs
//
// 断言：
//   1. 页面加载后 SW 处于 activated
//   2. Cache Storage 里有 ns-assets-<版本>，且 wasm/pck 都进了缓存
//   3. 首次加载的线上总量不会因为预热而翻倍（≤16MB）
//   4. 二次打开 <3s，且资源由 SW 提供（workerStart > 0）

const CDP = 'http://127.0.0.1:9222';
const URL_UNDER_TEST = process.env.URL || 'http://127.0.0.1:8080/index.html';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const targets = await (await fetch(`${CDP}/json/list`)).json();
const page = targets.find((t) => t.type === 'page');
if (!page) {
	console.error('没有可用页面，先启动 headless Edge 的 9222');
	process.exit(1);
}
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r) => (ws.onopen = r));
let id = 0;
const pend = new Map();
let bytes = 0;
ws.onmessage = (e) => {
	const m = JSON.parse(e.data);
	if (m.id && pend.has(m.id)) {
		pend.get(m.id)(m.result);
		pend.delete(m.id);
		return;
	}
	if (m.method === 'Network.loadingFinished') {
		bytes += m.params.encodedDataLength || 0;
	}
};
const send = (method, params = {}) =>
	new Promise((res) => {
		id += 1;
		pend.set(id, res);
		ws.send(JSON.stringify({ id, method, params }));
	});
const evalJs = async (expr) => {
	const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true });
	return r.result && r.result.value;
};

let pass = 0;
let fail = 0;
function check(name, ok, detail) {
	if (ok) {
		pass += 1;
		console.log(`[OK]   ${name}  ${detail || ''}`);
	} else {
		fail += 1;
		console.log(`[FAIL] ${name}  ${detail || ''}`);
	}
}

await send('Emulation.setDeviceMetricsOverride', { width: 844, height: 390, deviceScaleFactor: 2, mobile: true });
await send('Page.enable');
await send('Network.enable');

// 冷启动：先清掉这个源的所有缓存与 SW 注册，保证量的是首次
await send('Page.navigate', { url: URL_UNDER_TEST });
await sleep(1500);
await evalJs(`(async () => {
	const regs = await navigator.serviceWorker.getRegistrations();
	await Promise.all(regs.map(r => r.unregister()));
	const keys = await caches.keys();
	await Promise.all(keys.map(k => caches.delete(k)));
	return true;
})()`);

bytes = 0;
const t0 = Date.now();
await send('Page.reload', { ignoreCache: true });
let ready = -1;
while (Date.now() - t0 < 120000) {
	if (await evalJs('window.__nsState || null')) {
		ready = Date.now() - t0;
		break;
	}
	await sleep(100);
}
check('首次加载能进游戏', ready > 0, `${ready} ms`);

// 等预热完成（SW 收到 warm 后逐个 cache.add）
let cached = null;
for (let i = 0; i < 120; i += 1) {
	cached = await evalJs(`(async () => {
		const keys = await caches.keys();
		const name = keys.find(k => k.indexOf('ns-assets-') === 0);
		if (!name) return null;
		const cache = await caches.open(name);
		const wasm = await cache.match('index.wasm');
		const pck = await cache.match('index.pck');
		return { name, wasm: wasm ? (await wasm.clone().blob()).size : 0, pck: pck ? (await pck.clone().blob()).size : 0 };
	})()`);
	if (cached && cached.wasm > 0 && cached.pck > 0) break;
	await sleep(1000);
}
check('Cache Storage 建好并按版本命名', !!cached, cached && cached.name);
check('wasm 已进缓存', cached && cached.wasm > 30 * 1024 * 1024, cached && `${(cached.wasm / 1048576).toFixed(1)}MB`);
check('pck 已进缓存', cached && cached.pck > 1024 * 1024, cached && `${(cached.pck / 1048576).toFixed(2)}MB`);

const firstMB = bytes / 1048576;
check('首次加载总量没有因预热翻倍（≤16MB）', firstMB <= 16, `${firstMB.toFixed(1)}MB`);

// 二次打开
const reg = await evalJs(`(async () => {
	const r = await navigator.serviceWorker.getRegistration();
	return r ? (r.active ? 'activated' : 'installing') : 'none';
})()`);
check('SW 已激活', reg === 'activated', String(reg));

bytes = 0;
const t1 = Date.now();
await send('Page.reload');
let ready2 = -1;
while (Date.now() - t1 < 60000) {
	if (await evalJs('window.__nsState || null')) {
		ready2 = Date.now() - t1;
		break;
	}
	await sleep(50);
}
check('二次打开能进游戏', ready2 > 0, `${ready2} ms`);
check('二次打开 < 3000ms', ready2 > 0 && ready2 < 3000, `${ready2} ms（首次 ${ready} ms）`);

const worker = await evalJs(`(() => {
	const list = performance.getEntriesByType('resource').filter(e => /index\\.(wasm|pck)/.test(e.name));
	return list.map(e => ({ n: e.name.split('/').pop(), ws: e.workerStart || 0, body: e.transferSize || 0, dur: Math.round(e.duration) }));
})()`);
const byWorker = (worker || []).filter((e) => e.ws > 0).length;
check('二次打开的资源由 SW 提供', byWorker >= 1, JSON.stringify(worker));
const secondMB = bytes / 1048576;
check('二次打开几乎不产生流量（≤2MB）', secondMB <= 2, `${secondMB.toFixed(2)}MB`);

console.log(`\n==== ${pass} 通过 / ${fail} 失败 ====`);
process.exit(fail === 0 ? 0 : 1);
