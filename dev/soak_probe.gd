extends SceneTree

## 长局浸泡探针：跑满一整局（三章 + 三场 Boss + 无尽门），每 10 秒采一次内存与对象数。
##
## 目的：把「玩到一半突然退出」拆成两种可能——
##   内存持续爬升 = 泄漏，系统迟早回收标签页；
##   内存走平     = 不是泄漏，是运行环境（WebGL 上下文 / 系统内存压力）。
##
## 玩家保持不死（每帧补满血）且不做操作：这样能稳定跑到 400 秒以后，
## 覆盖三章切换、Boss 出场、楼层重建这些「一次性大分配」的时刻。
##
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/soak_probe.gd

const DURATION: float = 420.0
const SAMPLE_EVERY: float = 10.0

var _game: Node = null
var _started: bool = false
var _elapsed: float = 0.0
var _next: float = 0.0
var _start_mem: float = 0.0
var _peak: float = 0.0
var _rows: Array[Dictionary] = []


func _initialize() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	if packed == null:
		print("FAIL 主场景加载失败")
		quit()
		return
	root.add_child(packed.instantiate())


func _process(delta: float) -> bool:
	if _game == null:
		_game = root.get_child(root.get_child_count() - 1)
		return false

	if not _started:
		_started = true
		_game._on_menu_started("soak", 0)
		_start_mem = Performance.get_monitor(Performance.MEMORY_STATIC)
		print("起始静态内存 %.1f MB" % (_start_mem / 1048576.0))
		return false

	if not _game._external_pauses.is_empty():
		_game._set_external_pause("soak", false)
	if _game._state == 2:
		_game._choose(0)
		_game._pending_cards = 0
	if _game.player != null and is_instance_valid(_game.player):
		_game.player.health = _game.player.max_health

	_elapsed += delta
	if _elapsed < _next:
		return false
	_next += SAMPLE_EVERY

	var mem: float = Performance.get_monitor(Performance.MEMORY_STATIC)
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var objs: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	_peak = maxf(_peak, mem)
	_rows.append({
		"t": _elapsed,
		"mem": mem,
		"nodes": nodes,
		"objs": objs,
		"enemies": _game._enemies.size(),
		"gems": _game._gems.size(),
	})
	print("t=%6.1f mem=%6.1fMB nodes=%5d objs=%6d 敌=%3d 宝石=%3d 幕=%d 级=%d 卡=%d" % [
		_elapsed, mem / 1048576.0, nodes, objs,
		_game._enemies.size(), _game._gems.size(),
		_game._stage_index, _game._level, _game._cards_taken if "_cards_taken" in _game else -1,
	])

	if _elapsed >= DURATION:
		_report()
		return true
	return false


func _report() -> void:
	print("")
	print("=== 浸泡汇总")
	print("起始 %.1f MB / 峰值 %.1f MB / 增长 %+.1f MB" % [
		_start_mem / 1048576.0, _peak / 1048576.0, (_peak - _start_mem) / 1048576.0,
	])
	if _rows.size() >= 6:
		# 前 1/3 与后 1/3 的平均值相比：只增不减才是泄漏，锯齿是正常回收
		var k: int = _rows.size() / 3
		var a: float = 0.0
		var b: float = 0.0
		for i in range(k):
			a += float(_rows[i]["mem"])
			b += float(_rows[_rows.size() - 1 - i]["mem"])
		a /= float(k)
		b /= float(k)
		print("前段均值 %.1f MB / 后段均值 %.1f MB / 差 %+.1f MB" % [
			a / 1048576.0, b / 1048576.0, (b - a) / 1048576.0,
		])
		print("判读：差值在 ±5 MB 内视为无泄漏；超过 +20 MB 说明有东西只进不出。")
