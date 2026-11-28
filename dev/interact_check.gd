extends SceneTree

## 商人按键交互自检。纯接线断言，不开画面。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/interact_check.gd
##
## 覆盖五件事（对应 docs/优化方案 §5.1）：
##   1. 走近只亮提示，不再自动弹窗（旧行为是走进 OPEN_RADIUS 就 emit）
##   2. 提示半径 150：120px 亮、168px 灭
##   3. 按 interact 动作才开店；离太远按了没用
##   4. 关店后进入 leave_gate：站在原地不亮提示、按键不重开
##   5. 走开超过 LEAVE_RADIUS 后气泡重新亮起，可再次开店
##
## 不动 shop_check 的 37 项：那些断言直接调 _on_merchant_request 走买卖流程，
## 距离校验只放在新的 _try_open_shop 入口，不碰老函数。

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


func _run() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	_game = packed.instantiate()
	root.add_child(_game)
	await process_frame
	_game._on_menu_started("交互探针", HeroClass.WARRIOR)
	_game.story_enabled = false
	if _game.story_panel != null and _game.story_panel.is_open():
		_game.story_panel.skip()
	await process_frame

	var m: Merchant = _game._merchant
	_check("商人在场", is_instance_valid(m))
	if not is_instance_valid(m):
		return
	_check("提示半径 = 150", is_equal_approx(Merchant.PROMPT_RADIUS, 150.0),
		"%f" % Merchant.PROMPT_RADIUS)
	# 只查"常量定义"被移除；注释里提到旧名说明这段历史是有据可查的，不该误判
	_check("旧 OPEN_RADIUS 常量已移除（走近不再自动开店）",
		not ("const OPEN_RADIUS" in _source("res://scripts/merchant.gd")))
	_check("离开半径仍是 168", is_equal_approx(Merchant.LEAVE_RADIUS, 168.0))
	_check("project.godot 有 interact 动作", InputMap.has_action("interact"))
	var events: Array = InputMap.action_get_events("interact")
	_check("interact 绑定了两个键（E/F）", events.size() == 2, "%d" % events.size())
	_check("近距气泡初始未亮（商人在远处密室）", not m.is_prompt_visible())

	print("\n[走近：只亮提示，不自动开店]")
	# 把玩家挪到商人 120px 处。直接改坐标，不走寻路——这里验的是距离判定。
	_move_player_to(m, 120.0)
	await process_frame
	await process_frame
	_check("120px：气泡亮起", m.is_prompt_visible())
	_check("120px：可交互", m.can_interact())
	_check("走近后仍是 PLAYING（没有自动弹窗）", _game._state == _game.State.PLAYING,
		"%d" % _game._state)
	_check("走近后商店面板不可见", _game.hud._panel.visible == false)

	print("\n[太远按键无效]")
	_move_player_to(m, 260.0)
	await process_frame
	await process_frame
	_check("260px：气泡灭", not m.is_prompt_visible())
	_check("260px：不可交互", not m.can_interact())
	_game._try_open_shop()
	_check("远距按 E 不开店", _game._state == _game.State.PLAYING,
		"%d" % _game._state)

	print("\n[近距按键开店]")
	_move_player_to(m, 140.0)
	await process_frame
	await process_frame
	_check("140px：气泡亮（提示宽）", m.is_prompt_visible())
	_game._try_open_shop()
	_check("按 interact 进 SHOP", _game._state == _game.State.SHOP,
		"%d" % _game._state)
	_check("商店面板已开", _game.hud._panel.visible == true)
	_check("开店时触屏层收起", not _game.touch.is_active())

	print("\n[关店后原地不重开]")
	_game._close_shop()
	await process_frame
	_check("关店回到 PLAYING", _game._state == _game.State.PLAYING,
		"%d" % _game._state)
	# headless 桌面下 _enabled=false，set_active(true) 后 is_active() 仍为 false；
	# 这里验的是接线存在：开店收起 / 关店恢复两处必须成对，否则手机商店会被隔层点击。
	if _game.touch.has_touch():
		_check("关店后触屏层恢复", _game.touch.is_active())
	else:
		var src: String = _source("res://scripts/game.gd")
		_check("开店收起 / 关店恢复 触屏层成对",
			src.contains("touch.set_active(false)") and src.contains("touch.set_active(true)"))
	_check("进入 leave_gate", m._leave_gate == true)
	_check("关店后气泡不亮", not m.is_prompt_visible())
	_game._try_open_shop()
	_check("原地按键不重开", _game._state == _game.State.PLAYING,
		"%d" % _game._state)
	await process_frame
	await process_frame
	_check("站着不动也不自动亮提示", not m.is_prompt_visible())

	print("\n[走开后重新可交易]")
	_move_player_to(m, Merchant.LEAVE_RADIUS + 12.0)
	await process_frame
	await process_frame
	_check("走开 180px 解除 leave_gate", m._leave_gate == false)
	_move_player_to(m, 120.0)
	await process_frame
	await process_frame
	_check("再次靠近气泡重新亮", m.is_prompt_visible())
	_game._try_open_shop()
	_check("可以再次开店", _game._state == _game.State.SHOP,
		"%d" % _game._state)


func _move_player_to(m: Merchant, dist: float) -> void:
	if not is_instance_valid(_game.player) or not is_instance_valid(m):
		return
	_game.player.global_position = m.global_position + Vector2(dist, 0.0)
	_game.player.reset_physics_interpolation()


func _source(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text: String = f.get_as_text()
	f.close()
	return text
