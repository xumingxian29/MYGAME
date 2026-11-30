extends SceneTree

## 血条 70% 刻度线的视觉验收：拍三种血量下的左上角 HUD。
## 用法：godot --path . --script res://dev/hud_cap_shot.gd
## 输出 .workbuddy/hud_cap_*.png（只裁左上角 360×120，看条不看地图）。
## 不做断言——逻辑断言在 dev/regen_check.gd。

const OUT_DIR: String = "res://.workbuddy/"
const CROP: Rect2i = Rect2i(0, 0, 360, 120)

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
			_game._on_menu_started("血条刻度", HeroClass.WARRIOR)
			_game.story_enabled = false
			if _game.story_panel != null and _game.story_panel.is_open():
				_game.story_panel.skip()
			_step = 1
			_frames = 0
		1:
			if _frames < 10 or not is_instance_valid(_game.player):
				return false
			_set_ratio(0.92)
			_step = 2
			_frames = 0
		2:
			if _frames < 6:
				return false
			_snap("hud_cap_above")
			_set_ratio(0.70)
			_step = 3
			_frames = 0
		3:
			if _frames < 6:
				return false
			_snap("hud_cap_on")
			_set_ratio(0.48)
			_step = 4
			_frames = 0
		4:
			if _frames < 6:
				return false
			_snap("hud_cap_below")
			_finish()
			return true
	return false


## 直接写 health 并发一次信号，绕开无敌帧与 hud 的平滑——只为了拍到某个刻度值
func _set_ratio(ratio: float) -> void:
	var p: Player = _game.player
	p.health = p.max_health * ratio
	p.health_changed.emit(p.health, p.max_health)
	_game.hud.set_health(p.health, p.max_health)


func _snap(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img == null:
		return
	var region: Image = img.get_region(CROP)
	var path: String = OUT_DIR + name + ".png"
	region.save_png(path)
	_shots.append("%s  %dx%d" % [path, region.get_width(), region.get_height()])


func _finish() -> void:
	var f: FileAccess = FileAccess.open(OUT_DIR + "hud_cap_shots.txt", FileAccess.WRITE)
	if f == null:
		return
	for line in _shots:
		f.store_line(line)
	f.close()
	quit()
