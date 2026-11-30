// 移动端崩溃守卫的浏览器端验证（原生 CDP，无第三方依赖）。
//
// 用法：
//   1) python -m http.server 8123 --directory build/web
//   2) msedge --headless=new --remote-debugging-port=9222 about:blank
//   3) node dev/web_crash_check.mjs
//
// 验四件事，都是 headless GDScript 测不到的：
//   ① 引擎真的把 canvas 交出来了（守卫挂在它上面）；
//   ② 触发 webglcontextlost 后不再弹阻塞式英文 alert（会变成 Page.javascriptDialogOpening）；
//   ③ 中文浮层出现，localStorage 里留下崩溃记录；
//   ④ 2.6 秒后自动重进（页面导航），不是停在黑屏上等玩家强退。

const CDP = 'http://127.0.0.1:9222';
const URL_UNDER_TEST = process.env.WEB_URL || process.argv[2] || 'http://127.0.0.1:8123/index.html';
const sleeps = (ms) => new Promise((r) => setTimeout(r, ms));

const lines = [];
const fails = [];
function log(s) { lines.push(s); process.stdout.write(s + '\n'); }
function check(name, ok, detail) {
	if (ok) log(`[OK]   ${name}${detail ? '  ' + detail : ''}`);
	else { log(`[FAIL] ${name}${detail ? '  ' + detail : ''}`); fails.push(name); }
}

class Cdp {
	constructor(ws) {
		this.ws = ws;
		this.id = 0;
		this.pending = new Map();
		this.dialogs = [];
		this.navigations = 0;
		this.errors = [];
		ws.addEventListener('message', (ev) => {
			const msg = JSON.parse(ev.data);
			if (msg.id !== undefined) {
				const p = this.pending.get(msg.id);
				if (p) {
					this.pending.delete(msg.id);
					if (msg.error) p.reject(new Error(JSON.stringify(msg.error)));
					else p.resolve(msg.result);
				}
				return;
			}
			if (msg.method === 'Page.javascriptDialogOpening') this.dialogs.push(msg.params.message);
			if (msg.method === 'Page.frameNavigated' && !msg.params.frame.parentId) this.navigations++;
			if (msg.method === 'Runtime.exceptionThrown') {
				const d = msg.params.exceptionDetails;
				this.errors.push('EXCEPTION: ' + (d.exception ? d.exception.description : d.text));
			}
			if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type === 'error') {
				this.errors.push('console.error: ' + (msg.params.args || []).map((a) => a.value ?? a.description ?? '').join(' '));
			}
		});
	}
	send(method, params = {}) {
		const id = ++this.id;
		return new Promise((resolve, reject) => {
			this.pending.set(id, { resolve, reject });
			this.ws.send(JSON.stringify({ id, method, params }));
		});
	}
	async evaluate(expression) {
		const r = await this.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
		if (r.exceptionDetails) throw new Error('evaluate 异常: ' + JSON.stringify(r.exceptionDetails));
		return r.result.value;
	}
	async shot(name) {
		const r = await this.send('Page.captureScreenshot', { format: 'png' });
		writeFileSync(`.workbuddy/${name}.png`, Buffer.from(r.data, 'base64'));
	}
}

import { writeFileSync, mkdirSync } from 'node:fs';

async function main() {
	mkdirSync('.workbuddy', { recursive: true });
	// 直接新建一个标签页打开被测地址：导航一个已有的 about:blank 会被
	// 浏览器的首启弹窗（同步确认）抢焦点，evaluate 会落到别的文档上——
	// 第一次跑就踩了这个，读到的 document 里既没有 #status 也没有 canvas。
	const targets = await (await fetch(`${CDP}/json/list`)).json();
	const pages = targets.filter((t) => t.type === 'page' && t.url.indexOf('edge://') !== 0);
	const page = pages[0];
	if (!page) throw new Error('没有可用的 page target');

	const ws = new WebSocket(page.webSocketDebuggerUrl);
	await new Promise((res, rej) => { ws.addEventListener('open', res); ws.addEventListener('error', rej); });
	const cdp = new Cdp(ws);

	await cdp.send('Page.enable');
	await cdp.send('Runtime.enable');

	// 无头浏览器偶尔会把 Page.navigate 吞掉（尤其刚启动的前几秒），
	// 这里最多重试三次，而不是一次失败就判"产品坏了"。测试脚手架的问题
	// 和产品的问题必须分开，否则下一个人会去修错的地方。
	let committed = false;
	const bust = (URL_UNDER_TEST.includes('?') ? '&' : '?') + 'p=' + Date.now();
	for (let attempt = 0; attempt < 3 && !committed; attempt++) {
		await cdp.send('Page.navigate', { url: URL_UNDER_TEST + bust + '&a=' + attempt });
		for (let i = 0; i < 24; i++) {
			await sleeps(250);
			try {
				const snap = await cdp.evaluate(`({ url: location.href, canvas: !!document.getElementById('canvas') })`);
				if (snap && snap.url.indexOf('index.html') >= 0 && snap.canvas) { committed = true; break; }
			} catch (e) {
				/* 导航中执行上下文会被替换，忽略 */
			}
		}
	}
	check('导航落到 index.html 且 canvas 就绪', committed);

	let loaded = false;
	for (let i = 0; i < 400; i++) {
		await sleeps(300);
		const gone = await cdp.evaluate(`!document.getElementById('status')`);
		if (gone) { loaded = true; break; }
	}
	check('加载完成', loaded, loaded ? '' : '120 秒内没走完加载');

	const canvasReady = await cdp.evaluate(`!!document.getElementById('canvas')`);
	check('canvas 存在（守卫挂得上）', canvasReady);
	const alertPatched = await cdp.evaluate(`String(window.alert).indexOf('showCrashOverlay') >= 0`);
	check('window.alert 已被接管', alertPatched);

	const before = cdp.navigations;
	const fired = await cdp.evaluate(`(() => {
		const c = document.getElementById('canvas');
		c.dispatchEvent(new Event('webglcontextlost', { cancelable: true }));
		return true;
	})()`);
	check('派发 webglcontextlost 成功', fired);
	await sleeps(400);

	const overlay = await cdp.evaluate(`(() => {
		const el = document.getElementById('crash-layer');
		return el ? el.innerText.replace(/\\s+/g, ' ').trim() : '';
	})()`);
	check('出现中文恢复浮层', overlay.length > 0, overlay.slice(0, 40));
	check('浮层文案正确', overlay.indexOf('画面被系统回收') >= 0, overlay.slice(0, 30));
	check('没有弹阻塞式 alert', cdp.dialogs.length === 0, cdp.dialogs.join(' | '));

	const rec = await cdp.evaluate(`localStorage.getItem('ns_last_crash')`);
	let kind = '';
	try { kind = JSON.parse(rec).kind; } catch (e) { kind = ''; }
	check('崩溃原因写进了 localStorage', kind === 'context_lost', rec || 'null');
	await cdp.shot('web_crash_overlay');

	// 自动重进：浮层 2.6 秒后 reload。这里用 100ms 轮询，
	// 因为导航一旦提交，执行上下文会被替换，sleep 太久会错过整个加载期。
	let reloaded = false;
	for (let i = 0; i < 60; i++) {
		await sleeps(100);
		if (cdp.navigations > before) { reloaded = true; break; }
	}
	check('2.6 秒后自动重进页面', reloaded, `导航 ${before} → ${cdp.navigations}`);

	let loadedAgain = false;
	for (let i = 0; i < 300; i++) {
		await sleeps(200);
		try {
			if (await cdp.evaluate(`!document.getElementById('status')`)) { loadedAgain = true; break; }
		} catch (e) {
			/* 导航中上下文可能还不存在 */
		}
	}
	check('重进后正常进入游戏（加载层已移除，不是黑屏）', loadedAgain);

	// 异常浮条停留 6 秒：这是"玩家真的能看见并截图"的验证点。
	// 早先只写加载页那行小字，实测二次加载 1 秒内就随加载层一起消失。
	let toast = '';
	for (let i = 0; i < 30; i++) {
		try {
			toast = await cdp.evaluate(`(() => { const t = document.getElementById('crash-toast'); return t ? t.textContent : ''; })()`);
		} catch (e) { /* 同上 */ }
		if (toast) break;
		await sleeps(200);
	}
	check('加载完成后浮条提示上次异常', toast.indexOf('上次异常退出') >= 0, toast || '没有浮条');

	check('全程无脚本异常', cdp.errors.length === 0, cdp.errors.slice(0, 2).join(' | '));

	writeFileSync('.workbuddy/web_crash.txt', lines.join('\n') + '\n');
	log('');
	log(`=== 崩溃守卫：${fails.length === 0 ? '全部通过' : fails.length + ' 项失败'}`);
	process.exit(fails.length === 0 ? 0 : 1);
}

main().catch((e) => {
	console.error(e);
	process.exit(2);
});
