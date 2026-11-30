extends SceneTree

## 穿墙者截图：断续外环、瞄准虚线、穿墙弹的虚线圈。
## 用法：godot --path . --script res://dev/hunter_shot.gd   （不能 headless，要渲染）
## 输出 .workbuddy/hunter_*.png
##
## 这三样都是"只能靠眼睛验"的东西：虚线在墙底上还看不看得清、460 像素够不够长、
## 那圈断环比普通怪的实心环是否能一眼区分。断言在 dev/hunter_check.gd。

const OUT_DIR: String = "res://.workbuddy/"

var _game: Node = null
var _frames: int = 0
var _step: int = 0
var _shots: PackedStringArray = []


func _initialize() -> void:
	root.add_child(load("res://MY主场景.tscn").instantiate())


func _process(_delta: float) -> bool:
	if _game == null:
		_game = root.get_child(root.get_child_count() - 1)
		if _game == null:
			return false
		_game.story_enabled = false
		_game._on_menu_started("hunter_shot", HeroClass.WARRIOR)
		return false

	_frames += 1
	if _game._state == 2:
		_game._choose(0)
		return false

	match _step:
		0:
			if _frames < 4:
				return false
			for e in _game._enemies:
				if is_instance_valid(e):
					e.free()
			_game._enemies.clear()
			_step = 1
			_frames = 0
		1:
			# 玩家站定，穿墙者摆在右上方 210 像素，正处在"瞄准"那 0.45 秒里。
			# 再放两只普通怪当对照组：实心环 vs 断续环的差别必须一眼看出来。
			if _frames < 2:
				return false
			var p: Player = _game.player
			p.global_position = _game.maze.start_pos()
			p.reset_physics_interpolation()
			_game._create_enemy(Enemy.Kind.HUNTER, false,
				p.global_position + Vector2(150.0, -140.0))
			var h: Enemy = _game._enemies[_game._enemies.size() - 1]
			h._hunter_phase = 1
			h._hunter_t = 0.0
			h._hunter_aim = (p.global_position - h.global_position).normalized()
			h.queue_redraw()
			_game._create_enemy(Enemy.Kind.GRUNT, false,
				p.global_position + Vector2(-130.0, -120.0))
			_game._create_enemy(Enemy.Kind.GRUNT, false,
				p.global_position + Vector2(-60.0, 150.0))
			# 一发正在飞的穿墙弹，检查那圈虚线圈
			_game._on_hunter_shot(h.global_position + Vector2(90.0, 60.0),
				Vector2(-1.0, 0.35).normalized())
			_step = 2
			_frames = 0
		2:
			# 让那发弹飞一会儿（它要离开枪口才看得见虚线圈）
			if _frames < 12:
				return false
			# 再把它定回"瞄准到一半"：18 帧足够它把这一枪放出去，
			# 直接截会拍到 phase=2（虚线已经消失）。清掉 target 让它彻底停住，
			# 否则它会在快照那一帧又把枪放掉。
			var hunter: Enemy = _game._enemies[0]
			for e in _game._enemies:
				if is_instance_valid(e) and e.kind == Enemy.Kind.HUNTER:
					hunter = e
			hunter.target = null
			hunter._hunter_phase = 1
			hunter._hunter_t = Enemy.HUNTER_SHOT_WINDUP * 0.7
			hunter.queue_redraw()
			_step = 3
			_frames = 0
		3:
			if _frames < 3:
				return false
			_snap("hunter_1_aim")
			_finish()
			return true
	return false


func _snap(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img == null:
		return
	var path: String = OUT_DIR + name + ".png"
	img.save_png(path)
	_shots.append("%s  %dx%d" % [path, img.get_width(), img.get_height()])


func _finish() -> void:
	var f: FileAccess = FileAccess.open(OUT_DIR + "hunter_shots.txt", FileAccess.WRITE)
	if f == null:
		return
	for line in _shots:
		f.store_line(line)
	f.close()
	quit()
