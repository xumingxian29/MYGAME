extends SceneTree

## 商人按键交互截图：走近后的头顶气泡 + 触屏交互圆钮。
## 用法：godot --path . --script res://dev/merchant_shot.gd
##      （触屏圆钮要带着 --touch 或真机；桌面拍到的是"E 交易"气泡）
## 输出 .workbuddy/merchant_*.png。不做断言——断言在 dev/interact_check.gd。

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
		return false

	_frames += 1
	match _step:
		0:
			if _frames < 6:
				return false
			_game._on_menu_started("商人截图", HeroClass.WARRIOR)
			_game.story_enabled = false
			if _game.story_panel != null and _game.story_panel.is_open():
				_game.story_panel.skip()
			_step = 1
			_frames = 0
		1:
			if _frames < 6:
				return false
			var m = _game._merchant
			if is_instance_valid(m) and is_instance_valid(_game.player):
				# 走到 100px：气泡亮、圆钮亮
				_game.player.global_position = m.global_position + Vector2(100.0, 0.0)
				_game.player.reset_physics_interpolation()
			_step = 2
			_frames = 0
		2:
			if _frames < 12:
				return false
			_snap("merchant_prompt")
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
	var f: FileAccess = FileAccess.open(OUT_DIR + "merchant_shots.txt", FileAccess.WRITE)
	if f == null:
		return
	for line in _shots:
		f.store_line(line)
	f.close()
	quit()
