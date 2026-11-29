extends SceneTree

## 主界面两层自检。纯接线断言，不开画面。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/menu_layer_check.gd
##
## 覆盖五件事：
##   1. 默认停在第一层，两层容器互斥可见
##   2. 点模式卡进第二层，_mode 跟着变；返回按钮回第一层
##   3. open() 末尾新增的 layer 参数不改变前 6 参含义
##   4. started 信号仍是 5 参，无尽传 chapter=-1，故事传真实章号
##   5. 静音双胞胎按钮文案同步、第二层面板不出屏

const SAVE_PATH: String = "user://records.json"

var _pass: int = 0
var _fail: int = 0
var _backup: String = ""
var _had_save: bool = false


func _initialize() -> void:
	_backup_save()
	await _run()
	_restore_save()
	print("\n==== %d 通过 / %d 失败 ====" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("  ok   ", label)
	else:
		_fail += 1
		print("  FAIL ", label, "  ", detail)


func _backup_save() -> void:
	_had_save = FileAccess.file_exists(SAVE_PATH)
	if not _had_save:
		return
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file != null:
		_backup = file.get_as_text()
		file.close()


func _restore_save() -> void:
	if not _had_save:
		if FileAccess.file_exists(SAVE_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
		return
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(_backup)
		file.close()


func _run() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	var game: Node = packed.instantiate()
	root.add_child(game)
	await process_frame
	var menu: Node = game.start_menu
	var players: Array[Dictionary] = []

	print("\n[默认第一层]")
	menu.open("探针", players, HeroClass.WARRIOR, true, Difficulty.DEFAULT, 0)
	await process_frame
	_check("默认停在第一层", menu._layer == 0, "%d" % menu._layer)
	_check("第一层容器可见", menu._layer1.visible)
	_check("第二层容器隐藏", not menu._box.visible)
	_check("两张模式大卡", menu._mode_cards.size() == 2, "%d" % menu._mode_cards.size())
	_check("模式卡高度按触屏收一档",
		int(menu._mode_cards[0].custom_minimum_size.y) == 104,
		"%d" % int(menu._mode_cards[0].custom_minimum_size.y))

	print("\n[点卡进第二层 + 返回]")
	menu._on_mode_card(0)
	await process_frame
	_check("点故事卡进第二层", menu._layer == 1 and menu._box.visible
		and not menu._layer1.visible, "layer=%d" % menu._layer)
	_check("点卡同时选了故事模式", menu._mode == 0, "%d" % menu._mode)
	menu._on_back_pressed()
	await process_frame
	_check("返回按钮回第一层", menu._layer == 0 and menu._layer1.visible)
	menu._on_mode_card(1)
	await process_frame
	_check("点无尽卡选了无尽模式", menu._mode == 1, "%d" % menu._mode)
	_check("无尽仍隐藏章节按钮（内部 visible 值）", not menu._chapter_buttons[0].visible)
	_check("第一层说明跟着模式切换", menu._mode_desc.text.contains("无尽模式"),
		menu._mode_desc.text)

	print("\n[open 第七参：直接进第二层]")
	menu.open("探针", players, HeroClass.WARRIOR, false, Difficulty.HARD, 0, 1)
	await process_frame
	_check("layer=1 直接显示配置层", menu._layer == 1 and menu._box.visible)
	_check("前 6 参仍生效：硬核", menu._difficulty == Difficulty.HARD,
		"%d" % menu._difficulty)
	_check("前 6 参仍生效：难度说明跟着更新",
		menu._difficulty_desc.text.contains("硬核"), menu._difficulty_desc.text)
	_check("桌面卡片高度回到 118",
		int(menu._mode_cards[0].custom_minimum_size.y) == 118,
		"%d" % int(menu._mode_cards[0].custom_minimum_size.y))

	print("\n[started 契约：仍是 5 参]")
	var emitted: Array = []
	menu.started.connect(func(name: String, hero: int, diff: int, mode: int, chapter: int) -> void:
		emitted.append([name, hero, diff, mode, chapter]))
	menu._start_with("探针")
	await process_frame
	_check("开局只发一次", emitted.size() == 1, "%d" % emitted.size())
	if emitted.size() == 1:
		var args: Array = emitted[0]
		_check("信号仍是 5 参", args.size() == 5, "%d" % args.size())
		_check("故事模式传真实章节号", int(args[4]) >= 0, str(args[4]))
	menu.open("探针", players, HeroClass.WARRIOR, false, Difficulty.DEFAULT, 1)
	menu._start_with("探针")
	await process_frame
	if emitted.size() == 2:
		_check("无尽模式传 chapter=-1", int(emitted[1][4]) == -1, str(emitted[1][4]))

	print("\n[昵称清空兜底]")
	menu.open("探针", players, HeroClass.WARRIOR, true, Difficulty.DEFAULT, 0, 1)
	# 注意：不能用 menu._input —— 它与 Node 的内置虚函数 _input() 同名，
	# 从外部取到的会是 Callable 而不是 LineEdit 字段。只能走 get()。
	var field: LineEdit = menu.get("_input")
	var clear_btn: Button = menu._clear_btn
	field.text = "旧昵称"
	field.caret_column = 3
	menu._on_clear_name()
	await process_frame
	_check("清空按钮把昵称置空", field.text == "", "'%s'" % field.text)
	_check("清空后光标在开头", field.caret_column == 0, "%d" % field.caret_column)
	_check("清空按钮文案", clear_btn.text == "清空", clear_btn.text)
	# 空名字直接开局不该崩：ScoreBoard.sanitize 会退回默认昵称
	_check("空昵称开局会退回默认名", ScoreBoard.sanitize("") == ScoreBoard.DEFAULT_NAME,
		ScoreBoard.sanitize(""))

	print("\n[静音双胞胎 + 面板留边]")
	var text_l1: String = menu._mute_btn_l1.text
	var text_l2: String = menu._mute_btn.text
	_check("两层静音按钮文案一致", text_l1 == text_l2 and not text_l1.is_empty(),
		"%s / %s" % [text_l1, text_l2])
	menu._show_layer(1)
	game.hud.show_chapter_clear({
		"chapter_title": "第一章 · 铁门内外", "next_title": "第二章 · 镜厅回声",
		"kills": 0, "elite_kills": 0, "time_text": "0:00", "level": 1,
		"score": 0, "stage": 1, "is_best": false,
	})
	var vp: Vector2 = root.get_visible_rect().size
	var bottom: float = game.hud._panel.position.y + game.hud._panel.size.y
	_check("面板不出屏", bottom <= vp.y + 1, "bottom=%.0f vp=%.0f" % [bottom, vp.y])
	game.hud.hide_chapter_clear()
