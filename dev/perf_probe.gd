extends SceneTree

## 移动端闪退排查探针：量化「每帧提交量」与「内存趋势」。
##
## 移动端闪退只有两类根因，两类在这里都能看出形状：
##   A. 渲染压力过大 → 每帧 draw call / 图元数爆掉，GPU 看门狗杀掉上下文；
##   B. 内存只增不减 → 对象数、静态内存持续爬升，系统回收标签页。
##
## 与 bot.gd 的区别：bot 关心「这局怎么死的」，本探针关心「这帧要画多少东西」。
## 玩家故意不动（idle），因为那是最坏情况——敌人围上来最多、宝石堆满地面。
##
## 用法：
##   窗口模式（能读到 draw call）：godot --path . --script res://dev/perf_probe.gd
##   无头模式（只能读内存/对象数）：godot --headless --path . --script res://dev/perf_probe.gd

var _game: Node = null
var _started: bool = false
var _elapsed: float = 0.0
var _next_sample: float = 0.0
var _max_dc: int = 0
var _max_objs: int = 0
var _max_prims: int = 0
var _peak_mem: float = 0.0
var _start_mem: float = 0.0
var _peak_enemies: int = 0
var _peak_gems: int = 0
var _samples: Array[Dictionary] = []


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
		if _game == null:
			return false
		return false

	if not _started:
		_started = true
		_game._on_menu_started("perf", 0)
		_start_mem = Performance.get_monitor(Performance.MEMORY_STATIC)
		print("=== 起始静态内存 %.1f MB" % (_start_mem / 1048576.0))
		return false

	if _game._state == 3:
		print("=== 玩家死亡，提前收尾")
		_finish()
		return true

	_elapsed += delta
	if _elapsed < _next_sample:
		return false
	_next_sample += 2.0

	var dc: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var objs: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var mem: float = Performance.get_monitor(Performance.MEMORY_STATIC)
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var fps: float = Performance.get_monitor(Performance.TIME_FPS)
	var enemies: int = _game._enemies.size() if _game._enemies != null else 0
	var gems: int = _game._gems.size() if _game._gems != null else 0

	_max_dc = maxi(_max_dc, dc)
	_max_objs = maxi(_max_objs, objs)
	_max_prims = maxi(_max_prims, prims)
	_peak_mem = maxf(_peak_mem, mem)
	_peak_enemies = maxi(_peak_enemies, enemies)
	_peak_gems = maxi(_peak_gems, gems)
	_samples.append({"t": _elapsed, "dc": dc, "mem": mem})

	print("t=%5.1f fps=%5.1f dc=%5d objs=%5d prims=%7d mem=%6.1fMB nodes=%5d 敌=%3d 宝石=%3d" % [
		_elapsed, fps, dc, objs, prims, mem / 1048576.0, nodes, enemies, gems,
	])

	if _elapsed >= 100.0:
		_finish()
		return true
	return false


func _finish() -> void:
	print("")
	print("=== 汇总：峰值 draw call %d / 对象 %d / 图元 %d" % [_max_dc, _max_objs, _max_prims])
	print("=== 峰值静态内存 %.1f MB（起始 %.1f MB，增长 %+.1f MB）" % [
		_peak_mem / 1048576.0, _start_mem / 1048576.0, (_peak_mem - _start_mem) / 1048576.0,
	])
	print("=== 峰值 在场敌人 %d / 地面宝石 %d" % [_peak_enemies, _peak_gems])
	# 前半段与后半段的内存斜率：只增不减才是泄漏，锯齿形是正常 GC
	if _samples.size() >= 8:
		var mid: int = _samples.size() / 2
		var a: float = float(_samples[mid]["mem"])
		var b: float = float(_samples[_samples.size() - 1]["mem"])
		var span: float = float(_samples.size() - 1 - mid) * 2.0
		print("=== 后半段内存斜率 %+.2f MB/秒（接近 0 = 无泄漏）" % ((b - a) / 1048576.0 / maxf(span, 1.0)))
