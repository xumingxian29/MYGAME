// 离线缓存：把引擎资源（wasm / pck / worklet）收进 Cache Storage。
//
// 为什么需要它：GitHub Pages 给的是 `Cache-Control: max-age=600`，过期后靠 ETag
// 协商（304 不重传 body），所以"第二次打开"通常很快——但 iOS Safari 会主动回收
// 磁盘缓存，被回收后每次打开都像首次，要重新下 10MB。Cache Storage 比 HTTP 缓存
// 稳得多，装过一次之后即使断网也能进游戏。
//
// 版本号由 dev/stamp_build.py 在构建时替换成 pck+wasm 的哈希。**文件名不带哈希**
// （仍是 index.wasm / index.pck）：带哈希就要保证旧文件在线上多留一个版本，
// 否则缓存了旧 HTML 的玩家会在发版后 10 分钟内拿到 404——那个坑比缓存更糟。
// 代价只是"发版后第一次打开可能还是旧版本"，这本来就是缓存的正常语义。
//
// 只接管三个后缀：html / js / png 交给浏览器自己的 HTTP 缓存，SW 不掺和——
// 少一层就很难写出"改了代码但玩家拿不到"的 bug。

const BUILD = '__BUILD_ID__';
const CACHE = 'ns-assets-' + BUILD;
// 与 index.html 的 GODOT_CONFIG 一一对应（executable = "index"）
const ASSETS = [
	'index.wasm',
	'index.pck',
	'index.audio.worklet.js',
	'index.audio.position.worklet.js',
];

self.addEventListener('install', function () {
	// 新版本立刻待命，不等旧页面的标签关掉
	self.skipWaiting();
});

self.addEventListener('activate', function (event) {
	event.waitUntil((async function () {
		const keys = await caches.keys();
		await Promise.all(
			keys
				.filter(function (k) {
					return k.indexOf('ns-assets-') === 0 && k !== CACHE;
				})
				.map(function (k) {
					return caches.delete(k);
				}),
		);
		await self.clients.claim();
	})());
});

function isAsset(url) {
	return /\.(wasm|pck)$/.test(url.pathname) || /\.worklet\.js$/.test(url.pathname);
}

self.addEventListener('fetch', function (event) {
	const req = event.request;
	if (req.method !== 'GET') {
		return;
	}
	const url = new URL(req.url);
	if (url.origin !== self.location.origin || !isAsset(url)) {
		return;
	}
	event.respondWith((async function () {
		const cache = await caches.open(CACHE);
		const hit = await cache.match(req);
		if (hit) {
			return hit;
		}
		const res = await fetch(req);
		// 只缓存完整成功响应：206 / opaque 存进去会变成半截文件，
		// 下次直接拿它实例化 wasm 会报编译错误，比不缓存更难查。
		if (res.status === 200 && res.type === 'basic') {
			cache.put(req, res.clone()).catch(function () {});
		}
		return res;
	})());
});

// 首屏加载时 SW 可能还没接管页面（install → activate 要几十毫秒，而引擎
// 一拿到脚本就开始下 wasm），所以首次加载的资源不一定被 fetch 事件看到。
// 页面加载完后发一条 warm 消息，由 SW 自己把资源补进缓存：
// cache.add() 走 HTTP 缓存（刚下过、还在 max-age 内），不会再下一遍。
self.addEventListener('message', function (event) {
	if (!event.data || event.data.type !== 'warm') {
		return;
	}
	event.waitUntil((async function () {
		const cache = await caches.open(CACHE);
		for (const name of ASSETS) {
			const hit = await cache.match(name);
			if (hit) {
				continue;
			}
			try {
				await cache.add(name);
			} catch (err) {
				// 单个文件补失败不影响游戏：下次打开还有机会
			}
		}
	})());
});
