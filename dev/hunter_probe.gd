extends SceneTree

## 穿墙者的实机探针（诊断用，不是回归自检）。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/hunter_probe.gd
##
## 回答的是自检回答不了的问题：**它在真实一局里到底多久出现一次、放几枪**。
## 玩家无敌且一直往"最远的敌人方向"走，所以量到的是"它出现得多不多"，
## 不是"玩家能不能活"——后面这件事只能靠人试。

var _hunters: int = 0
var _seen: Dictionary = {}
var _shots: int = 0
var _shot_ids: Dictionary = {}
var _first_at: float = -1.0
## 每只穿墙者的出生时间与存活时长，用来回答"它到底能不能活到开第一枪"
var _born: Dictionary = {}
var _lifes: Array[float] = []
var _game: Node = null


func _initialize() -> void:
	var packed: PackedScene = load("res://MY主场景.tscn")
	var game: Node = packed.instantiate()
	_game = game
	root.add_child(game)
	await process_frame
	game._on_menu_started("探针", HeroClass.RANGER)
	game.story_enabled = false
	if game.story_panel != null and game.story_panel.is_open():
		game.story_panel.skip()
	await process_frame

	var frames: int = 60 * 300
	for i in range(frames):
		await physics_frame
		if not is_instance_valid(game.player):
			break
		game.player.grant_invuln(2.0)
		# 选卡与挑门会暂停整局时钟（_state=2 时 _elapsed 不走），
		# 不处理的话 300 秒的循环只能跑出 18 秒的游戏时间。
		if game._state == 2:
			game._choose(0)
		if game._awaiting_portal and not game._portals.is_empty():
			game._on_portal_requested(game._portals[0])
		_tick_move(game)
		_count(game)
	print("=== 300 秒内：穿墙者出现 %d 次，首次在 %.1f 秒，穿墙弹 %d 发 ==="
		% [_hunters, _first_at, _shots])
	print("寿命：%s 秒" % str(_lifes))
	print("elapsed=%.1f 总造怪=%d 场上=%d 击杀=%d"
		% [game._elapsed, game._next_serial, game._enemies.size(), game._kills])
	quit(0)


## 极简走位：往"所有敌人的平均位置的反方向"走，顺便躲开最近的那只。
func _tick_move(game: Node) -> void:
	var player: Player = game.player
	var away: Vector2 = Vector2.ZERO
	for e in game._enemies:
		if not is_instance_valid(e) or e.kind == Enemy.Kind.BOSS:
			continue
		var d: Vector2 = player.global_position - e.global_position
		var l: float = d.length()
		if l < 1.0:
			continue
		away += d / l / maxf(l / 120.0, 1.0)
	if away.length_squared() < 0.0001:
		away = Vector2.RIGHT
	var to: Vector2 = player.global_position + away.normalized() * player.move_speed * 0.0167
	if game.maze != null:
		to = game.maze.constrain(player.global_position, to, player.BODY_RADIUS)
	player.global_position = to


func _count(game: Node) -> void:
	for e in game._enemies:
		if not is_instance_valid(e) or e.kind != Enemy.Kind.HUNTER:
			continue
		var id: int = e.get_instance_id()
		if _seen.has(id):
			continue
		_seen[id] = true
		_born[id] = game._elapsed
		_hunters += 1
		if _first_at < 0.0:
			_first_at = game._elapsed
	for id in _born.keys():
		var still: bool = false
		for e in game._enemies:
			if is_instance_valid(e) and e.get_instance_id() == id:
				still = true
				break
		if not still:
			_lifes.append(game._elapsed - float(_born[id]))
			_born.erase(id)
	for c in game.world.get_children():
		if not (c is EnemyShot) or not (c as EnemyShot).phase_walls:
			continue
		var sid: int = c.get_instance_id()
		if _shot_ids.has(sid):
			continue
		_shot_ids[sid] = true
		_shots += 1
