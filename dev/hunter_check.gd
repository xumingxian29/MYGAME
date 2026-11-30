extends SceneTree

## 穿墙者自检。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/hunter_check.gd
##
## 这只怪的每一条设计前提都是一个"要么成立要么整个玩法崩掉"的硬条件，
## 所以逐条断言，而不是"跑一局看看有没有报错"：
##
##   1. 速度 = 玩家的 2.5 倍，而且是绝对值（不吃幕倍率）
##   2. 它穿墙，普通怪不穿——对照组必须有，否则"能穿墙"可能只是"没被拦住"
##   3. 它的子弹穿墙，别人的子弹不穿
##   4. 子弹比吐息快
##   5. 接触不造成伤害（贴着跑是常态）
##   6. 同屏最多一只

var _pass: int = 0
var _fail: int = 0
var _game: Node = null


func _initialize() -> void:
	await _run()
	print("\n==== %d 通过 / %d 失败 ====" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("  ok   ", label)
	else:
		_fail += 1
		print("  FAIL ", label, "  ", detail)


func _near(label: String, got: float, want: float, tol: float) -> void:
	_check(label, absf(got - want) <= tol, "%.3f vs %.3f ±%.3f" % [got, want, tol])


## 找一段"可走 - 墙 - 可走"的三连格。四个方向都找：只找水平方向的话，
## 某些种子的墙永远是两格厚，测试会随机报"没找到"——那是测试的问题，不是游戏的。
func _find_wall_gap(maze: MazeMap) -> Dictionary:
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	for y in range(2, maze.GRID_H - 2):
		for x in range(2, maze.GRID_W - 2):
			var c := Vector2i(x, y)
			if maze.is_walkable_cell(c):
				continue
			for d in dirs:
				if not maze.is_walkable_cell(c - d):
					continue
				if not maze.is_walkable_cell(c + d):
					continue
				return {
					"before": maze.cell_center(c - d),
					"wall": maze.cell_center(c),
					"after": maze.cell_center(c + d),
					"dir": Vector2(d),
				}
	return {}


## 连抽 n 次"现在能不能刷穿墙者"。抽中一次就返回 true。
## 用 400 次而不是一次：5% 的概率单抽说明不了任何问题，
## 但 400 次连否的概率是 1e-9 量级——那是代码错了，不是运气。
func _any_spawn(times: int) -> bool:
	for i in range(times):
		if _game.call("_can_spawn_hunter"):
			return true
	return false


func _run() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	var game: Node = packed.instantiate()
	_game = game
	root.add_child(game)
	await process_frame
	game._on_menu_started("穿墙探针", HeroClass.RANGER)
	game.story_enabled = false
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	await process_frame

	var maze: MazeMap = game.maze
	var player: Player = game.player
	_check("开局有迷宫", maze != null)
	if maze == null:
		return

	var gap: Dictionary = _find_wall_gap(maze)
	_check("找到一段「可走-墙-可走」", not gap.is_empty(),
		"整张图里没有一格墙夹在两块可走格之间")
	if gap.is_empty():
		return
	var before: Vector2 = gap["before"]
	var wall: Vector2 = gap["wall"]
	var axis: Vector2 = gap["dir"]

	# 清场：只留测试自己造的怪
	for e in game._enemies:
		if is_instance_valid(e):
			e.free()
	game._enemies.clear()
	await process_frame

	print("\n[数量与数值]")
	game._create_enemy(Enemy.Kind.HUNTER, false, before)
	var hunter: Enemy = game._enemies[game._enemies.size() - 1]
	_check("造出来的是穿墙者", hunter.kind == Enemy.Kind.HUNTER, "kind=%d" % hunter.kind)
	_check("算精英（结算面板与金币按精英走）", hunter.tier == 1, "tier=%d" % hunter.tier)
	_near("速度 = 玩家的 2.5 倍", hunter._current_speed(),
		player.move_speed * Enemy.HUNTER_SPEED_MULT, 0.5)
	_check("接触伤害为 0（贴着跑不扣血）", is_zero_approx(hunter.touch_damage),
		"%.1f" % hunter.touch_damage)
	_check("带穿墙标记", hunter.phasing)

	print("\n[穿墙 vs 被墙挡住]")
	# 一步跨过墙格：226×2.5×0.12 ≈ 68 像素，格子够大就能整格跨进去。
	# 用 _move_toward 而不是跑 _physics_process：要测的是"位移有没有被 constrain 拦下"，
	# 不是行为逻辑。行为在下面的开火测试里单独跑。
	var grunt: Enemy = Enemy.new()
	grunt.configure(10.0, hunter._current_speed(), false, Enemy.Kind.GRUNT)
	grunt.maze = maze
	grunt.target = player
	game.world.add_child(grunt)
	grunt.global_position = before
	grunt.reset_physics_interpolation()
	await physics_frame

	hunter._drift = 0.0
	hunter.separation = Vector2.ZERO
	hunter.global_position = before
	hunter.reset_physics_interpolation()
	await physics_frame
	hunter._move_toward(axis, 0.12)
	var hunter_moved: float = hunter.global_position.distance_to(before)
	_check("穿墙者一步跨进墙里", not maze.has_floor_at(hunter.global_position),
		"位移 %.1f，终点在可走格上" % hunter_moved)

	grunt._drift = 0.0
	grunt.separation = Vector2.ZERO
	grunt.global_position = before
	grunt.reset_physics_interpolation()
	await physics_frame
	grunt._move_toward(axis, 0.12)
	_check("普通怪被同一面墙挡住（对照组）", maze.has_floor_at(grunt.global_position),
		"位移 %.1f" % grunt.global_position.distance_to(before))
	grunt.free()

	print("\n[子弹穿墙]")
	var pass_shot := EnemyShot.new()
	pass_shot.target = player
	pass_shot.maze = maze
	pass_shot.phase_walls = true
	pass_shot.velocity = axis * 420.0
	pass_shot.damage = 0.0
	game.world.add_child(pass_shot)
	pass_shot.global_position = before
	pass_shot.reset_physics_interpolation()

	var stop_shot := EnemyShot.new()
	stop_shot.target = null
	stop_shot.maze = maze
	stop_shot.velocity = axis * 420.0
	stop_shot.damage = 0.0
	game.world.add_child(stop_shot)
	stop_shot.global_position = before
	stop_shot.reset_physics_interpolation()

	for i in range(24):
		await physics_frame
	_check("穿墙弹活着飞过墙", is_instance_valid(pass_shot),
		"24 帧后已被销毁（撞墙了）")
	_check("普通弹撞墙销毁（对照组）", not is_instance_valid(stop_shot),
		"它还活着")
	if is_instance_valid(pass_shot):
		var crossed: float = (pass_shot.global_position - wall).dot(axis)
		_check("穿墙弹确实到了墙的另一侧", crossed > 0.0, "越过墙心 %.1f" % crossed)
		pass_shot.free()

	print("\n[子弹速度与伤害]")
	_check("比吐息弹快", game.HUNTER_SHOT_SPEED > game.SPIT_SPEED,
		"%.0f vs %.0f" % [game.HUNTER_SHOT_SPEED, game.SPIT_SPEED])
	# 走真实链路：让 Game 接一次信号，看它造出什么弹
	game._on_hunter_shot(player.global_position + axis * 120.0, -axis)
	var made: EnemyShot = null
	for c in game.world.get_children():
		if c is EnemyShot and (c as EnemyShot).phase_walls and is_instance_valid(c):
			made = c
	_check("Game 收到信号后造的是穿墙弹", made != null,
		"world 里没有 phase_walls=true 的弹")
	if made != null:
		_near("弹速 = HUNTER_SHOT_SPEED", made.velocity.length(), game.HUNTER_SHOT_SPEED, 0.5)
		_near("伤害按幕倍率放大", made.damage,
			game.HUNTER_SHOT_DAMAGE * game._power_scale(), 0.01)
		made.free()

	print("\n[开火节奏]")
	# 把冷却推到线上，下一帧进瞄准、0.45 秒后开火
	hunter.global_position = player.global_position + axis * 200.0
	hunter.reset_physics_interpolation()
	hunter._hunter_phase = 0
	hunter._hunter_t = Enemy.HUNTER_SHOT_INTERVAL - Enemy.HUNTER_SHOT_WINDUP
	for i in range(4):
		await physics_frame
	_check("进入瞄准（定身 + 画虚线）", hunter._hunter_phase == 1,
		"phase=%d" % hunter._hunter_phase)
	var aim_locked: Vector2 = hunter._hunter_aim
	for i in range(int(Enemy.HUNTER_SHOT_WINDUP * 60.0) + 4):
		await physics_frame
	_check("瞄准后开火", hunter._hunter_phase == 2, "phase=%d" % hunter._hunter_phase)
	_check("瞄准方向在进入瞄准那一帧就锁死（不跟瞄）",
		is_equal_approx(hunter._hunter_aim.x, aim_locked.x)
		and is_equal_approx(hunter._hunter_aim.y, aim_locked.y))
	var fired: int = 0
	for c in game.world.get_children():
		if c is EnemyShot and (c as EnemyShot).phase_walls and is_instance_valid(c):
			fired += 1
	_check("真的飞出一发穿墙弹", fired >= 1, "world 里 %d 发（含上面手动造的残留？）" % fired)

	print("\n[同屏上限]")
	game._elapsed = game.HUNTER_START_TIME + 60.0
	_check("已有一只时 400 次全否", not _any_spawn(400),
		"有一只在场却放行了新的")
	hunter.free()
	await process_frame
	_check("不在场时 5% 概率能刷出来（400 次里至少一次）", _any_spawn(400),
		"400 次全是 false，概率算错了")
	game._elapsed = 0.0
	_check("开场 100 秒内一只都不出", not _any_spawn(400), "开场就放行了")
