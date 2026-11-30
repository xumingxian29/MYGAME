class_name Merchant
extends Node2D

## 密室里的商人：走近只出提示，按键 / 点触屏圆钮才开商店面板。
##
## 旧理由（已推翻）："手机上没键、走近自动触发已被传送门训练过一次"。
## 推翻原因：试玩反馈"一经过商人就弹窗，影响手感"。跑图时玩家的手在摇杆上，
## 任何非玩家主动的模态弹窗都是打断——门有二次确认，商人当时没有。
## 新规则：走近只出气泡提示，把"要不要交易"还给玩家。
## 键盘 E/F、触屏中下方圆钮都汇到 Game._try_open_shop()，共用 can_interact() 判定，
## 不会出现"键盘查距离、触屏不查"的分叉。
##
## 和 Portal 一样有 leave_gate：关店后必须走出 LEAVE_RADIUS 才允许再次交互，
## 否则玩家站在柜台前关一次店，气泡会立刻再亮、按一下又开。

signal request_shop(merchant: Merchant)

## 提示半径。比旧的 OPEN_RADIUS=104 更宽：**提示宽、触发宽**，才不会
## "贴着柜台还不亮气泡"；真正的开店还需玩家主动按键。
const PROMPT_RADIUS: float = 150.0
## 关店后必须走出这个距离。
const LEAVE_RADIUS: float = 168.0
## 脚下光晕的半径，只是定位提示，不参与交互判定。
const HALO_RADIUS: float = 58.0

var target: Node2D = null
## 气泡文案由 Game 注入：桌面写"E 交易"，触屏写"点这里交易"。
var touch_mode: bool = false

## 已发出开店请求、正在等玩家确认。语义不变：shop_check 直接读 is_pending()。
var _pending: bool = false
## 气泡是否可见。与 _pending 分开：_pending 一旦置真就不该再被"气泡"语义污染。
var _prompt_visible: bool = false
var _leave_gate: bool = false
var _age: float = 0.0


func _ready() -> void:
	# 和传送门同一层：在敌人之上、HUD 之下
	z_index = 2
	z_as_relative = false
	queue_redraw()


func _physics_process(delta: float) -> void:
	_age += delta
	queue_redraw()
	if not is_instance_valid(target):
		return
	var dist: float = global_position.distance_to(target.global_position)
	if _leave_gate:
		if dist > LEAVE_RADIUS:
			_leave_gate = false
		# 走开之前不亮提示：关店后站在原地反复按键不该立刻重开
		if _prompt_visible:
			_prompt_visible = false
			queue_redraw()
		return
	var visible_now: bool = not _pending and dist <= PROMPT_RADIUS
	if visible_now != _prompt_visible:
		_prompt_visible = visible_now
		queue_redraw()
	# 不再在这里 emit：开店完全由玩家主动触发（Game._try_open_shop）。


## 玩家按 E/F 或点触屏圆钮时由 Game 调用。
## 距离与 leave_gate 都在 Merchant 里判，两个输入入口共用这一处。
func can_interact() -> bool:
	return _prompt_visible and not _pending and not _leave_gate \
		and is_instance_valid(target) \
		and global_position.distance_to(target.global_position) <= PROMPT_RADIUS


## 供自检 / 截图脚本读气泡状态，不改变 _pending 的语义。
func is_prompt_visible() -> bool:
	return _prompt_visible


## 关店后调用：进入"等你走开"的状态。
func consume() -> void:
	_pending = false
	_prompt_visible = false
	_leave_gate = true
	queue_redraw()


func is_pending() -> bool:
	return _pending


## 关店后、还没走出 LEAVE_RADIUS 的那段。dev/bot.gd 用它决定"要不要再跑一趟"：
## 读 _leave_gate 要跨文件碰私有字段，接口化之后语义也更清楚。
func is_leave_gated() -> bool:
	return _leave_gate


## 一个柜台 + 一个戴帽子的商人 + 脚下一圈金色光晕。
## 自绘而不是用图标：项目里没有人物贴图，而"金色圆顶 + 柜台"这两笔
## 足够让玩家在迷宫尽头一眼认出这是个能交易的地方。
func _draw() -> void:
	var bob: float = sin(_age * 1.8) * 2.0
	var halo: float = 0.5 + 0.5 * sin(_age * 2.4)

	# 脚下光晕：定位提示。可交互与否改由头顶气泡表达。
	draw_circle(Vector2.ZERO, HALO_RADIUS * (0.92 + 0.06 * halo),
		Color(1.0, 0.86, 0.34, 0.06))
	draw_arc(Vector2.ZERO, HALO_RADIUS * (0.96 + 0.05 * halo), 0.0, TAU, 36,
		Color(1.0, 0.86, 0.34, 0.22), 2.0, true)

	# 头顶气泡：走近才亮，告诉玩家"可以按 E / 点按钮交易"。
	# 自绘而不是 Label 节点：这个提示跟着 bob 上下浮动，做成节点还要每帧同步坐标。
	if _prompt_visible:
		var text: String = "点这里交易" if touch_mode else "E 交易"
		var font: Font = UiKit.font()
		var size: int = 13
		var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var box_w: float = tw + 20.0
		var center: Vector2 = Vector2(0.0, -54.0 + bob)
		var r := Rect2(-box_w * 0.5, center.y - 13.0, box_w, 25.0)
		draw_rect(r, Color(0.10, 0.10, 0.15, 0.92))
		draw_rect(r, Color(1.0, 0.86, 0.34, 0.85), false, 1.5)
		# 气泡小尾巴：指向商人头顶
		draw_line(Vector2(-5.0, r.end.y), Vector2(0.0, r.end.y + 6.0),
			Color(1.0, 0.86, 0.34, 0.85), 1.5)
		draw_line(Vector2(5.0, r.end.y), Vector2(0.0, r.end.y + 6.0),
			Color(1.0, 0.86, 0.34, 0.85), 1.5)
		draw_string(font, Vector2(-tw * 0.5, r.position.y + 17.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.94, 0.72))

	# 柜台
	draw_rect(Rect2(-30.0, 12.0, 60.0, 18.0), Color(0.40, 0.31, 0.22))
	draw_rect(Rect2(-30.0, 12.0, 60.0, 4.0), Color(0.56, 0.44, 0.30))
	# 柜台上摆的货：三枚小方块，和三个货位对应
	for i in range(3):
		var x: float = -18.0 + float(i) * 18.0
		draw_rect(Rect2(x - 4.0, 4.0, 8.0, 8.0), Color(0.98, 0.86, 0.46))

	# 身体 + 头 + 帽子
	draw_circle(Vector2(0.0, 2.0 + bob), 14.0, Color(0.34, 0.29, 0.42))
	draw_circle(Vector2(0.0, -14.0 + bob), 9.0, Color(0.86, 0.72, 0.56))
	draw_rect(Rect2(-11.0, -27.0 + bob, 22.0, 5.0), Color(0.22, 0.19, 0.28))
	draw_rect(Rect2(-7.0, -33.0 + bob, 14.0, 7.0), Color(0.22, 0.19, 0.28))
