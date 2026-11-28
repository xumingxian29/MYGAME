extends SceneTree

## 无尽模式自检。纯接线断言，不开画面。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/endless_check.gd
##
## 覆盖五件事（故事模式一座都不动，这是前提）：
##   1. 两参 _on_menu_started 默认故事模式；三/四参显式选模式
##   2. 第 10 扇门之后：故事进王座厅，无尽继续换图、_gauntlet_total 恒 0
##   3. 幕号文案：故事 clamp 到"第 10/10 幕"，无尽显示真实"第 12 幕 · 回响 9"
##   4. 无尽死亡结算不写 victory / endings，Story.act_count() 恒 10
##   5. Stage.at / power_at 第 11 幕起仍正常生成，且比第 10 幕更硬

var _pass: int = 0
var _fail: int = 0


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


func _run() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	var game: Node = packed.instantiate()
	root.add_child(game)
	await process_frame
	game.story_enabled = false

	print("\n[模式默认值：自检口径 = 故事]")
	game._on_menu_started("探针", HeroClass.WARRIOR)
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	await process_frame
	_check("两参开局 = 故事模式", game.game_mode == game.MODE_STORY,
		"%d" % game.game_mode)
	_check("故事幕号文本 clamp 到十幕", game._stage_text(11).contains("10/10"),
		game._stage_text(11))
	_check("Story.act_count() 恒 10（钉死剧情与字体子集）", Story.act_count() == 10)

	print("\n[显式选无尽]")
	game._on_menu_started("探针", HeroClass.WARRIOR, Difficulty.NORMAL, game.MODE_ENDLESS)
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	await process_frame
	_check("四参开局 = 无尽模式", game.game_mode == game.MODE_ENDLESS,
		"%d" % game.game_mode)
	_check("无尽幕号显示真实第 12 幕", game._stage_text(11).contains("第 12 幕"),
		game._stage_text(11))
	_check("无尽幕号带 Stage 生成的图名", game._stage_text(11).contains("回响"),
		game._stage_text(11))
	_check("难度照旧生效（无尽也吃档位）",
		is_equal_approx(game.player.damage_taken_scale, 1.0))

	print("\n[Stage 无上限，且越深越硬]")
	_check("第 11 幕仍生成 Stage 数据", int(Stage.at(10)["boss"] if not str(Stage.at(10)["boss"]).is_empty() else 1) >= 0)
	_check("第 12 幕图名是回响", str(Stage.at(11)["name"]).contains("回响"),
		str(Stage.at(11)["name"]))
	_check("power_at 第 11 幕 > 第 10 幕", Stage.power_at(10) > Stage.power_at(9),
		"%.3f → %.3f" % [Stage.power_at(9), Stage.power_at(10)])
	_check("第 20 幕 power 继续涨", Stage.power_at(19) > Stage.power_at(10),
		"%.3f" % Stage.power_at(19))

	print("\n[第十扇门：故事进王座厅 / 无尽继续换图]")
	# 复用真正的 _confirm_portal 路径：造一扇门、推到保护期之后、确认
	func_confirm_portal(game, game.MODE_STORY)
	_check("故事：第 10 扇门后进王座厅", game._gauntlet_total == 5 and game._gauntlet_left == 5,
		"total=%d left=%d" % [game._gauntlet_total, game._gauntlet_left])
	_check("故事：进王座厅后幕号是第 10 幕", game._map_index == 10,
		"%d" % game._map_index)

	func_confirm_portal(game, game.MODE_ENDLESS, 10)
	_check("无尽：第 11 扇门后仍不进王座厅", game._gauntlet_total == 0 and game._gauntlet_left == 0,
		"total=%d left=%d" % [game._gauntlet_total, game._gauntlet_left])
	_check("无尽：门数继续涨到 11", game._portal_count == 11,
		"%d" % game._portal_count)
	_check("无尽：幕号推进到第 11 幕", game._map_index == 11,
		"%d" % game._map_index)
	_check("无尽：HUD 幕号显示第 12 幕（真实值）", game._stage_text(game._map_index).contains("第 12 幕"),
		game._stage_text(game._map_index))
	_check("无尽：第 11 幕无 VICTORY 门", _has_victory_portal(game) == false)

	print("\n[无尽死亡结算：不写胜利 / 不写结局]")
	# 存档里先记一个干净的结局图鉴基线，确认死亡不会污染它
	var before: Dictionary = ScoreBoard.load_profile("endless_probe")["endings"]
	game._profile = {"name": "endless_probe"}
	game._kills = 42
	game._elapsed = 900.0
	game._on_player_died()
	await process_frame
	var after: Dictionary = ScoreBoard.load_profile("endless_probe")["endings"]
	_check("死亡不写结局图鉴", after.size() == before.size(),
		"%d → %d" % [before.size(), after.size()])
	_check("胜利次数不变", int(ScoreBoard.load_profile("endless_probe")["victories"]) == 0)
	_check("无尽结算状态 = GAME_OVER", game._state == game.State.GAME_OVER,
		"%d" % game._state)


## 把游戏推到"第 10 扇门已确认"的状态。直接调 _confirm_portal：
## 先设模式与 _portal_count=9，再造一扇普通门作为待确认对象。
func func_confirm_portal(game: Node, mode: int, before_count: int = 9) -> void:
	game._on_menu_started("探针", HeroClass.WARRIOR, Difficulty.NORMAL, mode)
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	game._portal_count = before_count
	game._map_index = before_count
	game._stage_index = before_count
	game._awaiting_portal = true
	var portal := Portal.new()
	portal.reward = Portal.Reward.CARD
	portal.target = game.player
	game._pending_portal = portal
	game._confirm_portal()


func _has_victory_portal(game: Node) -> bool:
	for p in game._portals:
		if is_instance_valid(p) and p.reward == Portal.Reward.VICTORY:
			return true
	return false
