extends SceneTree

## 章末结算面板截图：过完第 4 扇门后的"继续 / 回主菜单"面板。
## 用法：godot --path . --resolution 960x540 --script res://dev/chapter_shot.gd
## 输出 .workbuddy/chapter_clear.png。面板留边断言在 dev/chapter_check.gd。

const OUT_DIR: String = "res://.workbuddy/"

var _game: Node = null
var _frames: int = 0
var _step: int = 0
var _gates: int = 0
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
			_game._on_menu_started("章节截图", HeroClass.WARRIOR, Difficulty.NORMAL, 0, 0)
			if _game.story_panel != null and _game.story_panel.is_open():
				_game.story_panel.skip()
			_step = 1
			_frames = 0
		1:
			if _frames < 8:
				return false
			if _game._state == _game.State.STORY and _game.story_panel != null:
				_game.story_panel.skip()
				_frames = 0
				return false
			if _game._state == _game.State.LEVEL_UP:
				_game._choose(0)
				_frames = 0
				return false
			if _gates < 4:
				if _game._portals.is_empty():
					_game._open_portals(_game.player.global_position)
					_frames = 0
					return false
				_game._pending_portal = _game._portals[0]
				_game._confirm_portal()
				_gates += 1
				_frames = 0
				return false
			_step = 2
			_frames = 0
		2:
			if _frames < 12:
				return false
			_snap("chapter_clear")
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
	var f: FileAccess = FileAccess.open(OUT_DIR + "chapter_shots.txt", FileAccess.WRITE)
	if f == null:
		quit()
		return
	for line in _shots:
		f.store_line(line)
	f.close()
	quit()
