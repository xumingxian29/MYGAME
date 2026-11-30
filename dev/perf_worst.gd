extends SceneTree

## 最坏情况渲染探针：把「后期一屏」直接摆出来，量每帧提交量。
##
## 为什么需要它：idle 探针跑不到后期（玩家 60~80 秒就死），而后期的画量是
## 怪 40 只 + 宝石上百颗 + 粒子同时在场。移动端闪退如果与渲染压力有关，
## 只可能在这一段数字难看，所以把这一段人工造出来。
##
## 分三段采样，用来把「基础场景」和「宝石文字」的成本拆开：
##   A 段：40 只敌人
##   B 段：40 只敌人 + 150 颗宝石（宝石每帧 draw_string，是最可疑的一项）
##   C 段：再加满粒子
##
## 用法：godot --path . --script res://dev/perf_worst.gd

const PHASE_TIME: float = 2.2
const SAMPLE_AT: float = 1.4

var _game: Node = null
var _started: bool = false
var _phase: int = 0
var _phase_t: float = 0.0
var _sampled: bool = false
var _rows: Array[String] = []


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
		_game._on_menu_started("perf", 0)
		return false

	# 桌面窗口失焦会被暂停；升级选卡也会暂停整棵树。探针要的是持续负载，两者都解掉。
	if not _game._external_pauses.is_empty():
		_game._set_external_pause("probe", false)
	if _game._state == 2:
		_game._choose(0)
		_game._pending_cards = 0

	_phase_t += delta

	if _phase == 1 and _game._enemies.size() < 36:
		_fill_enemies(40 - _game._enemies.size())
	if _game.player != null and is_instance_valid(_game.player):
		_game.player.health = 99999.0

	if _phase_t >= SAMPLE_AT and not _sampled:
		_sampled = true
		_sample()
		print("  " + _rows[_rows.size() - 1])

	if _phase_t >= PHASE_TIME:
		_phase_t = 0.0
		_sampled = false
		_phase += 1
		match _phase:
			1:
				print("[probe] A 段：铺 40 只敌人")
				_fill_enemies(40)
			2:
				print("[probe] B 段：再铺 150 颗宝石")
				_fill_gems(150)
			3:
				print("[probe] C 段：再加满粒子")
				_fill_sparks()
			4:
				_report()
				return true
	return false


func _fill_enemies(n: int) -> void:
	var kinds: Array[int] = [Enemy.Kind.GRUNT, Enemy.Kind.CHARGER, Enemy.Kind.SPITTER, Enemy.Kind.BOMBER]
	var center: Vector2 = _game.player.global_position
	for i in range(n):
		var a: float = TAU * float(i) / float(maxi(n, 1))
		var at: Vector2 = center + Vector2(cos(a), sin(a)) * randf_range(180.0, 340.0)
		_game._create_enemy(kinds[i % kinds.size()], i % 7 == 0, at)


func _fill_gems(n: int) -> void:
	var center: Vector2 = _game.player.global_position
	for i in range(n):
		var a: float = TAU * float(i) / float(maxi(n, 1)) + randf() * 0.4
		var at: Vector2 = center + Vector2(cos(a), sin(a)) * randf_range(40.0, 420.0)
		_game._spawn_gem(at, 1 + (i % 9) * 3)


func _fill_sparks() -> void:
	if _game._sparks == null:
		return
	for i in range(6):
		var at: Vector2 = _game.player.global_position + Vector2(randf_range(-200, 200), randf_range(-200, 200))
		_game._sparks.burst(at, Color(1.0, 0.7, 0.4), 40)


func _sample() -> void:
	var dc: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var objs: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var mem: float = Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var fps: float = Performance.get_monitor(Performance.TIME_FPS)
	var label: String = ["菜单", "A 敌人40", "B +宝石150", "C +粒子", "结束"][clampi(_phase, 0, 4)]
	_rows.append("%-11s dc=%4d objs=%5d prims=%6d mem=%6.1fMB fps=%4.1f 敌=%3d 宝石=%3d" % [
		label, dc, objs, prims, mem, fps,
		_game._enemies.size(), _game._gems.size(),
	])


func _report() -> void:
	print("")
	print("=== 最坏情况渲染量")
	for r in _rows:
		print(r)
	print("")
	print("判读：draw call 上千或 B 段相对 A 段暴涨，说明宝石文字/图元是主要瓶颈。")
