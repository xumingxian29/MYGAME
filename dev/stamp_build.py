#!/usr/bin/env python3
"""把 build/web/sw.js 生成出来，版本号取 pck+wasm 的哈希。

Service Worker 的版本只能靠 sw.js 的字节变化来触发更新：内容一变，浏览器
就装新的 SW，install 时 skipWaiting、activate 时把旧版本缓存整批删掉。
所以每次发版都必须重写这个文件——版本号没变就等于没发版。

用法：
    python dev/stamp_build.py            # 在仓库根目录跑
也由 deploy_pages.sh 自动调用（导出与 --no-export 两条路径都要）。

只依赖标准库：这个脚本要在任何有 Python 的机器上都能跑。
"""

import hashlib
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
BUILD = os.path.normpath(os.path.join(ROOT, "build", "web"))
TEMPLATE = os.path.normpath(os.path.join(ROOT, "web", "sw.js"))
PARTS = ["index.pck", "index.wasm"]


def fail(msg: str) -> None:
    sys.exit("stamp_build: " + msg)


def main() -> None:
    if not os.path.isfile(TEMPLATE):
        fail("找不到模板 %s" % TEMPLATE)
    missing = [p for p in PARTS if not os.path.isfile(os.path.join(BUILD, p))]
    if missing:
        fail("build/web 里缺少 %s，先导出一次" % ", ".join(missing))

    digest = hashlib.sha256()
    for name in PARTS:
        with open(os.path.join(BUILD, name), "rb") as f:
            # 分块读：wasm 有 38MB，一次性读进来没必要
            for chunk in iter(lambda: f.read(1 << 20), b""):
                digest.update(chunk)
    build_id = digest.hexdigest()[:10]

    with open(TEMPLATE, "r", encoding="utf-8") as f:
        source = f.read()
    out = source.replace("__BUILD_ID__", build_id)
    dest = os.path.join(BUILD, "sw.js")
    with open(dest, "w", encoding="utf-8", newline="\n") as f:
        f.write(out)

    print("sw.js 已生成：版本 %s（%d 字节）" % (build_id, len(out.encode("utf-8"))))


if __name__ == "__main__":
    main()
