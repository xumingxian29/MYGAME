// 记录加载期间用户在屏幕上实际看到的进度文案变化。
// 目的：确认 wasm 下载那 60 秒里，进度条是在走还是"不动"。
//   THROTTLE=1 node dev/web_load_observe.mjs
const CDP = 'http://127.0.0.1:9222';
const URL_UNDER_TEST = process.env.URL || 'https://xumingxian29.github.io/MYGAME/index.html';
const THROTTLE = process.env.THROTTLE === '1';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const targets = await (await fetch(`${CDP}/json/list`)).json();
const ws = new WebSocket(targets.find((t) => t.type === 'page').webSocketDebuggerUrl);
await new Promise((r) => (ws.onopen = r));
let id = 0;
const pend = new Map();
ws.onmessage = (e) => {
	const m = JSON.parse(e.data);
	if (m.id && pend.has(m.id)) {
		pend.get(m.id)(m.result);
		pend.delete(m.id);
	}
};
const send = (method, params = {}) =>
	new Promise((res) => {
		id += 1;
		pend.set(id, res);
		ws.send(JSON.stringify({ id, method, params }));
	});
const evalJs = async (expr) => {
	const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true });
	return r.result && r.result.value;
};

await send('Emulation.setDeviceMetricsOverride', { width: 844, height: 390, deviceScaleFactor: 2, mobile: true });
await send('Network.enable');
await send('Network.setCacheDisabled', { cacheDisabled: true });
if (THROTTLE) {
	await send('Network.emulateNetworkConditions', {
		offline: false,
		latency: 150,
		downloadThroughput: (1.5 * 1024 * 1024) / 8,
		uploadThroughput: (0.6 * 1024 * 1024) / 8,
	});
	await send('Emulation.setCPUThrottlingRate', { rate: 4 });
}
await send('Page.enable');
await send('Page.navigate', { url: URL_UNDER_TEST + '?p=' + Date.now() });

const t0 = Date.now();
let last = '';
let seen = false;
const marks = [];
while (Date.now() - t0 < 180000) {
	const s = await evalJs(`(() => {
		if (location.href.indexOf('about:blank') === 0) return null;
		const p = document.getElementById('status-percent');
		const bar = document.getElementById('status-progress');
		const status = document.getElementById('status');
		return JSON.stringify({
			text: p ? p.textContent : '(无进度元素)',
			indeterminate: bar ? !bar.hasAttribute('value') : null,
			gone: !status,
			ready: !!window.__nsState,
		});
	})()`);
	if (s) {
		const o = JSON.parse(s);
		if (!o.gone) seen = true;
		const key = o.text + '|' + o.indeterminate + '|' + o.gone;
		if (key !== last) {
			marks.push({ t: Date.now() - t0, ...o });
			last = key;
		}
		if (o.ready || (o.gone && seen)) break;
	}
	await sleep(250);
}
console.log(`\n=== ${THROTTLE ? '慢 4G + 4x CPU' : '不限速'}：用户在屏幕上看到的进度 ===`);
for (const m of marks) {
	console.log(`${String(m.t).padStart(6)}ms  ${m.gone ? '加载层已移除' : m.text + (m.indeterminate ? '（不确定态进度条）' : '')}`);
}
const stuckFrom = marks.find((m) => m.indeterminate);
if (stuckFrom) {
	const after = marks.filter((m) => m.t > stuckFrom.t && !m.indeterminate);
	if (after.length) console.log(`\n不确定态持续 ${after[0].t - stuckFrom.t} ms（进度条不动）`);
	else console.log(`\n从 ${stuckFrom.t}ms 起一直是不确定态，直到加载结束`);
}
process.exit(0);
