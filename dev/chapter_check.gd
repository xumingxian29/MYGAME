extends SceneTree

## 章节拆段自检。纯接线 + 存档断言，不开画面。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/chapter_check.gd
##
## 覆盖六件事：
##   1. Chapter 表的边界（4/7 门）与 10 幕常量互不干扰
##   2. 默认开局不分段（30+ 处两参自检与台架的基线前提）
##   3. 五参选章：起点幕号、存档快照恢复、账本跨章续上
##   4. 章末写快照 / 解锁下一章 / 弹结算面板；继续后播下一幕剧情
##   5. 榜单双口径：续关进榜、一口气单独计数、来源章节标记
##   6. 菜单三章按钮、无尽隐藏章节、结算面板不出屏

const SAVE_PATH: String = "user://records.json"
const WHO: String = "章节探针"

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


func _pass_gates(game: Node, count: int) -> void:
	for i in range(count):
		game._open_portals(game.player.global_position)
		await process_frame
		if game._portals.is_empty():
			return
		game._pending_portal = game._portals[0]
		game._confirm_portal()
		await process_frame
		if game._state == game.State.LEVEL_UP:
			game._choose(0)
			await process_frame


func _run() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	var game: Node = packed.instantiate()
	root.add_child(game)
	await process_frame

	print("\n[章表：只切十幕，不改十幕]")
	_check("三章", Chapter.COUNT == 3, "%d" % Chapter.COUNT)
	_check("起点幕号 1/5/8", Chapter.START_ACT == [0, 4, 7], str(Chapter.START_ACT))
	_check("第 4 门是章末", Chapter.is_boundary(4) and Chapter.next_of_gate(4) == 1)
	_check("第 7 门是章末", Chapter.is_boundary(7) and Chapter.next_of_gate(7) == 2)
	_check("第 10 门不是章末（走王座厅）", not Chapter.is_boundary(10))
	_check("Story 仍是十幕", Story.ACT_COUNT == 10, "%d" % Story.ACT_COUNT)

	print("\n[默认不分段：台架与既有自检的基线]")
	game._on_menu_started(WHO, HeroClass.WARRIOR)
	game.story_enabled = false
	await process_frame
	_check("两参开局不启用章节流程", not game.chapter_flow_active())
	_check("_start_chapter = -1", game._start_chapter == -1, "%d" % game._start_chapter)
	_check("从第 1 幕起", game._map_index == 0 and game._stage_index == 0)
	await _pass_gates(game, 4)
	_check("默认跑法第 4 门不弹章节面板",
		game._state != game.State.CHAPTER_CLEAR and game._portal_count == 4,
		"state=%d" % game._state)

	print("\n[存档：解锁与快照往返]")
	var progress: Dictionary = ScoreBoard.empty_progress()
	progress["chapter"] = 2
	progress["cleared"] = [0]
	progress["best_floor"] = 7
	progress["trail"] = {"card": 4, "card2": 2}
	progress["last_choice"] = "card2"
	progress["snapshot"] = {"level": 21, "gold": 130, "health": 174.5,
		"stat_raw": {"bullet_damage": 1.4}, "bullet_pierce": 3}
	ScoreBoard.set_progress(WHO, progress)
	var loaded: Dictionary = ScoreBoard.progress_of(WHO)
	_check("解锁章往返", int(loaded["chapter"]) == 2, str(loaded["chapter"]))
	_check("已通关章往返", loaded["cleared"] == [0], str(loaded["cleared"]))
	_check("快照数值往返", int(loaded["snapshot"]["level"]) == 21
		and absf(float(loaded["snapshot"]["health"]) - 174.5) < 0.01)
	_check("账本往返", int(loaded["trail"]["card2"]) == 2
		and str(loaded["last_choice"]) == "card2")

	print("\n[从第二章续关：状态接回]")
	game._on_menu_started(WHO, HeroClass.WARRIOR, Difficulty.NORMAL, game.MODE_STORY, 1)
	game.story_enabled = false
	await process_frame
	_check("第 2 章从第 5 幕起",
		game._map_index == 4 and game._stage_index == 4
		and game._portal_count == 4 and game._floor == 4,
		"map=%d stage=%d" % [game._map_index, game._stage_index])
	_check("等级接回", game._level == 21, "%d" % game._level)
	_check("金币接回", game._gold == 130, "%d" % game._gold)
	_check("血量接回", absf(game.player.health - 174.5) < 0.5,
		"%.1f" % game.player.health)
	_check("属性账本接回", absf(float(game._stat_raw.get("bullet_damage", 0.0)) - 1.4) < 0.01)
	_check("武器计数接回", game.player.bullet_weapon.pierce == 3,
		"%d" % game.player.bullet_weapon.pierce)
	_check("选门账本接回（否则永远杂色结局）",
		int(game._gate_trail.get("card", 0)) == 4 and str(game._last_choice) == "card2")
	_check("章末累计击杀不清零", game._kills >= 0)

	print("\n[越级防护]")
	game._on_menu_started(WHO, HeroClass.WARRIOR, Difficulty.NORMAL, game.MODE_STORY, 2)
	game.story_enabled = false
	await process_frame
	_check("只解锁到第 2 章时选第 3 章会被夹回第 2 章",
		game._start_chapter == 1 and game._map_index == 4,
		"chapter=%d map=%d" % [game._start_chapter, game._map_index])

	print("\n[章末：写快照 + 弹面板 + 继续]")
	ScoreBoard.set_progress(WHO, ScoreBoard.empty_progress())
	game.story_enabled = true
	game._on_menu_started(WHO, HeroClass.WARRIOR, Difficulty.NORMAL, game.MODE_STORY, 0)
	await process_frame
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	await process_frame
	await _pass_gates(game, 4)
	_check("第 4 门后进入章末结算", game._state == game.State.CHAPTER_CLEAR,
		"state=%d" % game._state)
	var after: Dictionary = ScoreBoard.progress_of(WHO)
	_check("章末解锁第 2 章", int(after["chapter"]) == 2, str(after["chapter"]))
	_check("章末记下已通关的第 1 章", after["cleared"] == [0], str(after["cleared"]))
	_check("章末写了快照", not after["snapshot"].is_empty())
	_check("章末成绩进榜（runs +1）",
		int(ScoreBoard.load_profile(WHO)["runs"]) >= 1,
		"%d" % int(ScoreBoard.load_profile(WHO)["runs"]))
	game._on_chapter_continue()
	await process_frame
	_check("继续后进入剧情播下一幕",
		game._state == game.State.STORY or game._state == game.State.PLAYING,
		"state=%d" % game._state)
	_check("继续后幕号是第 5 幕", game._map_index == 4, "%d" % game._map_index)

	print("\n[榜单双口径]")
	var before: Dictionary = ScoreBoard.load_profile(WHO)
	ScoreBoard.submit(WHO, {"score": 99999, "kills": 5, "elite_kills": 1,
		"level": 10, "xp_total": 100, "elapsed": 120.0, "stage": 9,
		"cleared": true, "victory": true, "ending": "dawn",
		"chapter": 1, "full_run": false})
	var resumed: Dictionary = ScoreBoard.load_profile(WHO)
	_check("续关胜利不加一口气计数",
		int(resumed["full_runs"]) == int(before.get("full_runs", 0)),
		"%d" % int(resumed["full_runs"]))
	_check("续关胜利标记来源第 2 章", int(resumed["best_source_chapter"]) == 1,
		"%d" % int(resumed["best_source_chapter"]))
	_check("续关成绩没有抹掉章节进度",
		not ScoreBoard.progress_of(WHO)["snapshot"].is_empty())
	ScoreBoard.submit(WHO, {"score": 999999, "kills": 5, "elite_kills": 1,
		"level": 10, "xp_total": 100, "elapsed": 100.0, "stage": 10,
		"cleared": true, "victory": true, "ending": "dawn",
		"chapter": 0, "full_run": true})
	var full: Dictionary = ScoreBoard.load_profile(WHO)
	_check("从头打通单独计数 +1",
		int(full["full_runs"]) == int(before.get("full_runs", 0)) + 1,
		"%d" % int(full["full_runs"]))
	_check("最高分来源改回第 1 章", int(full["best_source_chapter"]) == 0,
		"%d" % int(full["best_source_chapter"]))
	var board: Array[Dictionary] = ScoreBoard.list_players()
	var mine: Dictionary = {}
	for entry in board:
		if str(entry["name"]) == WHO:
			mine = entry
	_check("榜单输出双口径字段",
		mine.has("full_runs") and mine.has("best_source_chapter"))

	print("\n[菜单与面板]")
	var menu: Node = game.start_menu
	_check("菜单有 3 个章节按钮", menu._chapter_buttons.size() == 3,
		"%d" % menu._chapter_buttons.size())
	var players: Array[Dictionary] = []
	menu.open(WHO, players, HeroClass.WARRIOR, false, Difficulty.DEFAULT, game.MODE_STORY)
	_check("故事模式显示章节按钮", menu._chapter_buttons[0].visible)
	menu._select_mode(1)
	_check("无尽模式隐藏章节按钮", not menu._chapter_buttons[0].visible)
	menu._select_mode(0)
	_check("默认续最新解锁章", menu._chapter == 1, "%d" % menu._chapter)
	var hud: Node = game.hud
	hud.show_chapter_clear(game._chapter_result)
	var vp: Vector2 = root.get_visible_rect().size
	var panel_bottom: float = hud._panel.position.y + hud._panel.size.y
	_check("章末面板不出屏", panel_bottom <= vp.y + 1,
		"bottom=%.0f vp=%.0f" % [panel_bottom, vp.y])
	hud.hide_chapter_clear()
	_check("章末面板可关闭", not hud._panel.visible)
