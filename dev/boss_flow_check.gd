extends SceneTree

## Boss 打法自检：壳、窗口、血量断点、狂怒、配平表。
## 用法：godot --headless --path . --fixed-fps 60 --script res://dev/boss_flow_check.gd
##
## 这份文件取代了 breach_check（破甲弹已删除）。它测的不是"招式长什么样"
## （那是 boss_check 的事），而是"什么时候能打、能打多少、什么时候强制换段"：
##
##   1. 免疫：出招与追击阶段，任何伤害都打不进去；窗口与崩解可以
##   2. 窗口：时长 = BOSS_VULN_TIME + 难度加成，倒计时归零自动回追击
##   3. 断点：一次伤害不能把血打穿断点线（66% / 33%），到点强制崩解
##   4. 崩解：定身、可打、1.8 秒后进入下一段；第二段之后进狂怒
##   5. 狂怒：速度 ×1.15、招间空当 ×0.8
##   6. 配平：三章血量单调递增，且落在"4~6 轮"的预算里
##
## 为什么会需要第 3 条：窗口内是全额输出，后期成型的卡组一个窗口能打掉
## 两条血——没有闸门，三段式就退化成两个过场动画。

const DT: float = 1.0 / 60.0
## 一次"必定打穿"的伤害。比任何 Boss 的血量都大一个量级。
const NUKE: float = 99999.0

var _out: PackedStringArray = []
var _fails: int = 0


func _initialize() -> void:
	_out.append("=== Boss 打法自检（壳 / 窗口 / 断点 / 狂怒）===")
	_out.append("")
	_test_shell()
	_test_window()
	_test_break_gate()
	_test_breakdown()
	_test_enrage()
	_test_table()
	_finish()


func _check(label: String, ok: bool, detail: String = "") -> void:
	var line: String = ("  OK   " if ok else "  FAIL ") + label
	if not detail.is_empty():
		line += "（%s）" % detail
	_out.append(line)
	if not ok:
		_fails += 1


func _near(label: String, got: float, want: float, tol: float) -> void:
	_check(label, absf(got - want) <= tol, "%.2f vs %.2f ±%.2f" % [got, want, tol])


func _make(hp: float = 1000.0, state: int = Enemy.BOSS_STATE_VULNERABLE) -> Enemy:
	var boss := Enemy.new()
	boss.configure_boss(hp, 60.0, "测试体", 0)
	boss._enter_boss_state(state)
	return boss


## 推进 n 帧。目标固定在 300 处：不触发追击距离，让状态机只受计时驱动。
func _step(boss: Enemy, frames: int) -> void:
	for i in range(frames):
		boss._tick_boss(DT, Vector2.RIGHT, 300.0)


# ---------------------------------------------------------------- 1. 免疫

func _test_shell() -> void:
	_out.append("[免疫]")
	var boss := _make(1000.0, Enemy.BOSS_STATE_ATTACK)
	var before: float = boss._health
	boss.take_damage(50.0)
	_check("出招阶段打不进", is_equal_approx(boss._health, before),
		"%.1f → %.1f" % [before, boss._health])

	boss._enter_boss_state(Enemy.BOSS_STATE_CHASE)
	before = boss._health
	boss.take_damage(50.0)
	_check("追击阶段打不进", is_equal_approx(boss._health, before),
		"%.1f → %.1f" % [before, boss._health])

	boss._enter_boss_state(Enemy.BOSS_STATE_VULNERABLE)
	boss.take_damage(50.0)
	_check("硬直窗口能打进", is_equal_approx(boss._health, before - 50.0),
		"%.1f → %.1f" % [before, boss._health])

	# bypass_shell 仍然要能直接打死：dev 自检与"清场"都靠它
	boss.take_damage(NUKE, true)
	_check("bypass_shell 无视壳", boss._dead, "血量 %.1f" % boss._health)
	if not boss._dead:
		boss.free()
	_out.append("")


# ---------------------------------------------------------------- 2. 窗口

func _test_window() -> void:
	_out.append("[窗口]")
	var boss := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	_check("基础窗口 = %.1fs" % Enemy.BOSS_VULN_TIME,
		is_equal_approx(boss.boss_vuln_time(), Enemy.BOSS_VULN_TIME),
		"%.2f" % boss.boss_vuln_time())
	# 窗口还剩一格血，不会被断点闸门挡住：33% 是第二个断点，这里降到 80% 无影响
	_step(boss, int(Enemy.BOSS_VULN_TIME * 60.0) + 4)
	_check("窗口结束回到追击", boss._boss_state == Enemy.BOSS_STATE_CHASE,
		"state=%d" % boss._boss_state)

	# 轻松档的 +0.4s 加成必须真的落到计时里，而不只是一个字段
	var easy := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	easy.vuln_bonus = 0.4
	_near("难度加成延长窗口", easy.boss_vuln_time(), Enemy.BOSS_VULN_TIME + 0.4, 0.001)
	var frames: int = int(Enemy.BOSS_VULN_TIME * 60.0) + 4
	_step(easy, frames)
	_check("加成窗口在基础时长之后仍然开着",
		easy._boss_state == Enemy.BOSS_STATE_VULNERABLE, "state=%d" % easy._boss_state)
	easy.free()
	_out.append("")


# ---------------------------------------------------------------- 3. 断点闸门

func _test_break_gate() -> void:
	_out.append("[断点闸门]")
	var boss := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	# 窗口里灌一发必杀级伤害：血必须停在 66%，而不是直接死
	boss.take_damage(NUKE)
	_near("一发打不穿第一个断点", boss._health, 1000.0 * Enemy.BOSS_BREAK_ONE, 0.01)
	_check("没被打死", not boss._dead, "血量 %.1f" % boss._health)

	# 下一帧状态机应该把它推进崩解
	_step(boss, 2)
	_check("到线立刻崩解", boss._boss_state == Enemy.BOSS_STATE_BREAKDOWN,
		"state=%d" % boss._boss_state)
	_check("崩解时算可打", boss.is_vulnerable(), "is_vulnerable=%s" % boss.is_vulnerable())

	boss.free()

	# 第二个断点同理，但落点换成 33%
	var boss2 := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	boss2._boss_break_used = 1
	boss2._boss_phase_index = 1
	boss2.take_damage(NUKE)
	_near("一发打不穿第二个断点", boss2._health, 1000.0 * Enemy.BOSS_BREAK_TWO, 0.01)
	boss2.free()

	# 两次断点都用完之后不再封底：崩解里可以把血打完
	var boss3 := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	boss3._boss_break_used = 2
	boss3.take_damage(NUKE)
	_check("两次断点之后可以打死", boss3._dead, "血量 %.1f" % boss3._health)
	if not boss3._dead:
		boss3.free()
	_out.append("")


# ---------------------------------------------------------------- 4. 崩解

func _test_breakdown() -> void:
	_out.append("[崩解]")
	var boss := _make(1000.0, Enemy.BOSS_STATE_VULNERABLE)
	boss.take_damage(NUKE)
	_step(boss, 2)
	_check("进入崩解", boss._boss_state == Enemy.BOSS_STATE_BREAKDOWN, "state=%d" % boss._boss_state)
	_check("崩解后进入二阶段", boss._boss_phase_index == 1, "phase=%d" % boss._boss_phase_index)

	# 崩解期间定身：把目标挪远，位置不应该变化
	var pos: Vector2 = boss.global_position
	_step(boss, int(Enemy.BOSS_BREAKDOWN_TIME * 30.0))
	_check("崩解期间定身", boss.global_position.distance_to(pos) < 0.01,
		"位移 %.3f" % boss.global_position.distance_to(pos))

	# 崩解结束后回到追击，且不再二次触发
	_step(boss, int(Enemy.BOSS_BREAKDOWN_TIME * 60.0))
	_check("崩解结束回到追击", boss._boss_state != Enemy.BOSS_STATE_BREAKDOWN,
		"state=%d" % boss._boss_state)
	_check("断点只触发一次", boss._boss_break_used == 1, "used=%d" % boss._boss_break_used)

	# 第二个断点：崩解 + 狂怒，且不换表（_boss_act 不被清零）。
	# 必须先回到窗口：崩解结束后它处于追击状态，那时打不进——这正是壳的规则。
	boss._enter_boss_state(Enemy.BOSS_STATE_VULNERABLE)
	boss.take_damage(NUKE)
	_step(boss, 2)
	_check("第二个断点也崩解", boss._boss_state == Enemy.BOSS_STATE_BREAKDOWN,
		"state=%d" % boss._boss_state)
	_check("第二个断点进入狂怒", boss._boss_enraged, "enraged=%s" % boss._boss_enraged)
	_check("两次断点都用掉了", boss._boss_break_used == 2, "used=%d" % boss._boss_break_used)
	boss.free()
	_out.append("")


# ---------------------------------------------------------------- 5. 狂怒

func _test_enrage() -> void:
	_out.append("[狂怒]")
	var calm := _make(1000.0, Enemy.BOSS_STATE_CHASE)
	var angry := _make(1000.0, Enemy.BOSS_STATE_CHASE)
	angry._boss_enraged = true
	# 狂怒的速度加在"走"上，不作用在冲锋——否则它会把自己甩出射程（见 enemy.gd）
	_near("狂怒行走 ×1.15", angry._boss_walk_scale(), Enemy.BOSS_ENRAGE_SPEED_SCALE, 0.001)
	_near("冲锋不受狂怒影响", angry._current_speed(), calm._current_speed(), 0.001)
	_near("招间空当 ×0.8", angry._boss_gap_scale(), Enemy.BOSS_ENRAGE_GAP_SCALE, 0.001)
	# 普通怪不该受影响：这条闸门只对 Boss 生效
	var grunt := Enemy.new()
	grunt.configure(10.0, 60.0, false, Enemy.Kind.GRUNT)
	grunt._boss_enraged = true
	_near("普通怪不受狂怒影响", grunt._boss_walk_scale(), 1.0, 0.001)
	grunt.free()
	calm.free()
	angry.free()
	_out.append("")


# ---------------------------------------------------------------- 6. 配平表

func _test_table() -> void:
	_out.append("[配平表]")
	var prev: float = 0.0
	for i in range(Stage.COUNT):
		var hp: float = float(Stage.at(i).get("boss_hp", 0.0))
		_check("第 %d 章有血量" % (i + 1), hp > 0.0, "%.0f" % hp)
		if i > 0:
			_check("第 %d 章比上一章更硬" % (i + 1), hp > prev, "%.0f > %.0f" % [hp, prev])
		# 表里的基准血量 × 动态缩放（0.75~1.6）才是实际值。
		# 基准上限 900 的理由：再高的话，弱 build 打一场要一分半，那不是难，是慢。
		_check("第 %d 章基准血量在 350~900 的预算内" % (i + 1), hp >= 350.0 and hp <= 900.0,
			"%.0f" % hp)
		prev = hp

	# 王座厅是五位连战，所以单看一位不该比第三章关底更硬（那会变成五场五分钟的长战）；
	# 但五位加起来必须远超一章的关底，否则"终局"这个词就没有分量。
	var gauntlet_first: float = 560.0
	var gauntlet_step: float = 90.0
	var stage_three: float = float(Stage.at(Stage.COUNT - 1).get("boss_hp", 0.0))
	_check("守门人每位落在关底的 35%~85%", gauntlet_first >= stage_three * 0.35
		and gauntlet_first <= stage_three * 0.85, "%.0f vs %.0f" % [gauntlet_first, stage_three])
	var gauntlet_total: float = 0.0
	for i in range(5):
		gauntlet_total += gauntlet_first + gauntlet_step * float(i)
	_check("五位连战总量 ≥ 关底两倍", gauntlet_total >= stage_three * 2.0,
		"%.0f vs %.0f" % [gauntlet_total, stage_three])
	_out.append("")


func _finish() -> void:
	_out.append("")
	if _fails == 0:
		_out.append("全部通过")
	else:
		_out.append("失败 %d 项" % _fails)
	var text: String = "\n".join(_out)
	print(text)
	var f := FileAccess.open("res://.workbuddy/boss_flow.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	quit(0 if _fails == 0 else 1)
