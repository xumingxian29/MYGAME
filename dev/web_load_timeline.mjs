// 量 Web 首屏加载时间轴，用来定位"移动端首次打开慢"到底慢在哪一段。
//
// 用法：
//   node dev/web_load_timeline.mjs                      # 线上，不限速
//   THROTTLE=1 node dev/web_load_timeline.mjs           # 线上，模拟慢 4G + 4x CPU 降速
//   URL=http://127.0.0.1:8080/index.html node dev/web_load_timeline.mjs
//
// 输出：每个资源的传输量/耗时、wasm 下载完到引擎跑起来的空档（= 编译 + 初始化）、
// 主线程长任务。需要先起 headless Edge 的 9222 调试端口与本地静态服务。

const CDP = 'http://127.0.0.1:9222';
const URL_UNDER_TEST = process.env.URL || 'https://xumingxian29.github.io/MYGAME/index.html';
const THROTTLE = process.env.THROTTLE === '1';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const targets = await (await fetch(`${CDP}/json/list`)).json();
const page = targets.find((t) => t.type === 'page');
if (!page) {
	console.error('没有可用的页面，先启动 headless Edge 的 9222 端口');
	process.exit(1);
}
const ws = new WebSocket(page.webSocketDebuggerUrl);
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
	const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true });
	return r.result && r.result.value;
};

const vp = THROTTLE ? { width: 844, height: 390 } : { width: 1280, height: 720 };
await send('Emulation.setDeviceMetricsOverride', { ...vp, deviceScaleFactor: 2, mobile: true });
if (THROTTLE) {
	// 慢 4G：下行约 1.5Mbps、往返 150ms。国内地铁/商场的真实体感大致在这条线附近。
	await send('Network.enable');
	await send('Network.emulateNetworkConditions', {
		offline: false,
		latency: 150,
		downloadThroughput: (1.5 * 1024 * 1024) / 8,
		uploadThroughput: (0.6 * 1024 * 1024) / 8,
	});
	// 中端安卓机的 CPU 大致是这台开发机的 1/4
	await send('Emulation.setCPUThrottlingRate', { rate: 4 });
}

await send('Page.enable');
await send('Network.enable');
// 一定要关缓存：不关的话第二次跑会直接从 disk cache 拿 wasm，
// transferSize=0、耗时 700ms，量出来的是"热缓存"而不是首次打开。
// WARM=1 时反过来——故意保留缓存，量"第二次打开"。
const WARM = process.env.WARM === '1';
await send('Network.setCacheDisabled', { cacheDisabled: !WARM });

// 注入探针：拦 WebAssembly.instantiateStreaming 记编译区间，并收集主线程长任务。
// 不注入的话只能看到"下载结束"和"引擎起来"两个点，中间 7 秒是黑盒。
await send('Page.addScriptToEvaluateOnNewDocument', {
	source: `(() => {
		window.__wasmT = { start: 0, end: 0 };
		const orig = WebAssembly.instantiateStreaming;
		if (orig) {
			WebAssembly.instantiateStreaming = function (...args) {
				window.__wasmT.start = performance.now();
				return orig.apply(this, args).then((r) => {
					window.__wasmT.end = performance.now();
					return r;
				});
			};
		}
		window.__longtasks = [];
		try {
			new PerformanceObserver((list) => {
				for (const e of list.getEntries()) {
					window.__longtasks.push({ start: Math.round(e.startTime), dur: Math.round(e.duration) });
				}
			}).observe({ entryTypes: ['longtask'] });
		} catch (e) {}
	})();`,
});
await send('Page.navigate', { url: URL_UNDER_TEST + (URL_UNDER_TEST.includes('?') ? '&' : '?') + 'p=' + Date.now() });

// 等到 __nsState 出现（Game._ready 跑完、菜单已经建好），最多 180 秒
const t0 = Date.now();
let readyMs = -1;
while (Date.now() - t0 < 180000) {
	const has = await evalJs('window.__nsState || null');
	if (has) {
		readyMs = Date.now() - t0;
		break;
	}
	await sleep(100);
}

const report = await evalJs(`(() => {
	const nav = performance.getEntriesByType('navigation')[0] || {};
	const res = performance.getEntriesByType('resource').map((e) => ({
		name: e.name.split('/').pop().split('?')[0],
		start: Math.round(e.startTime),
		end: Math.round(e.responseEnd),
		dur: Math.round(e.duration),
		body: e.transferSize || 0,
		decoded: e.decodedBodySize || 0,
	}));
	return {
		nav: {
			domInteractive: Math.round(nav.domInteractive || 0),
			domContentLoaded: Math.round(nav.domContentLoadedEventEnd || 0),
			load: Math.round(nav.loadEventEnd || 0),
		},
		res,
		state: window.__nsState ? JSON.parse(window.__nsState) : null,
		proxy: 0,
		mem: performance.memory ? Math.round(performance.memory.usedJSHeapSize / 1048576) : 0,
		wasm: window.__wasmT || null,
		longtasks: (window.__longtasks || []).filter((t) => t.dur >= 200),
	};
})()`);

console.log(`\n=== ${THROTTLE ? '慢 4G + 4x CPU 降速' : '不限速'} ===`);
console.log(`URL: ${URL_UNDER_TEST}`);
console.log(`引擎跑起来（__nsState 出现）: ${readyMs} ms`);
if (report) {
	console.log(`DOMContentLoaded ${report.nav.domContentLoaded} ms / load ${report.nav.load} ms`);
	console.log('\n资源  开始→结束(ms)  耗时  传输  解压后');
	const order = [...report.res].sort((a, b) => a.start - b.start);
	for (const r of order) {
		console.log(
			`${(r.name + '                    ').slice(0, 22)} ${String(r.start).padStart(6)}→${String(r.end).padStart(6)}  ${String(r.dur).padStart(6)}  ${(r.body / 1024).toFixed(0).padStart(6)}KB  ${(r.decoded / 1024).toFixed(0).padStart(6)}KB`,
		);
	}
	const wasm = order.find((r) => r.name === 'index.wasm');
	const pck = order.find((r) => r.name === 'index.pck');
	if (wasm) {
		const download = wasm.dur;
		console.log(`\nwasm 下载 ${download} ms（${(wasm.body / 1048576).toFixed(1)}MB 压缩后，解码 ${(wasm.decoded / 1048576).toFixed(1)}MB）`);
		console.log(`wasm 下载完 → 引擎起来：${Math.max(readyMs - wasm.end, 0)} ms（编译 + 引擎初始化 + 首场景）`);
		if (pck) console.log(`pck 下载 ${pck.dur} ms / ${(pck.body / 1024).toFixed(0)}KB`);
		console.log(`\n按占比排序：wasm 传输 ${(download / readyMs * 100).toFixed(0)}%，编译与初始化 ${((readyMs - wasm.end) / readyMs * 100).toFixed(0)}%`);
	}
	if (report.wasm && report.wasm.end > 0) {
		console.log(
			`\nwasm 编译（instantiateStreaming 区间）: ${Math.round(report.wasm.start)} → ${Math.round(report.wasm.end)} ms，耗时 ${Math.round(report.wasm.end - report.wasm.start)} ms`,
		);
	}
	if (report.longtasks && report.longtasks.length) {
		const total = report.longtasks.reduce((s, t) => s + t.dur, 0);
		console.log(`\n≥200ms 的主线程长任务 ${report.longtasks.length} 个，合计 ${total} ms：`);
		for (const t of report.longtasks.slice(0, 8)) console.log(`  ${t.start}ms 起，卡 ${t.dur}ms`);
	}
}
process.exit(0);
