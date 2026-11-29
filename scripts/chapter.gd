class_name Chapter
extends RefCounted

## 章节：把十幕切成三段，让 32 分钟的一局能分三次坐下来打。
##
## 这不是"三套关卡表"。十幕的剧情、Stage 表、敌人曲线全部原样保留，
## 章节只做两件事：①给定开局从第几幕起；②在哪两道门之后写存档快照。
## 所以台架（story_enabled=false）可以在章末直接续跑，量到的仍是完整十幕曲线。
##
## 为什么起点是 0 / 4 / 7 而不是 0 / 3 / 6：
## 第 1 章 1~4 幕、第 2 章 5~7 幕、第 3 章 8~10 幕 + 王座厅。
## 过第 4 扇门后 _map_index 变成 4（第 5 幕），过第 7 扇门后变成 7（第 8 幕）。

const COUNT: int = 3
## 每章起点幕号（0 起）
const START_ACT: Array[int] = [0, 4, 7]
## 每章终点幕号（0 起，含）
const END_ACT: Array[int] = [3, 6, 9]
## 过完第 N 扇门时到达章末（第 10 扇门走的是王座厅，不是章节边界）
const GATE_BOUNDARY: Array[int] = [4, 7]

const NAMES: Array[String] = ["第一章", "第二章", "第三章"]
const TITLES: Array[String] = ["铁门内外", "镜厅回声", "王座之夜"]
const SUBTITLES: Array[String] = [
	"从牢房到城门 · 1~4 幕",
	"穿过镜厅 · 5~7 幕",
	"通往王座 · 8~10 幕 + 守门人",
]


static func clamp_index(index: int) -> int:
	return clampi(index, 0, COUNT - 1)


static func name_of(index: int) -> String:
	return NAMES[clamp_index(index)]


static func title_of(index: int) -> String:
	return "%s · %s" % [NAMES[clamp_index(index)], TITLES[clamp_index(index)]]


static func subtitle_of(index: int) -> String:
	return SUBTITLES[clamp_index(index)]


## 已过 N 扇门时，玩家身处哪一章。4/7 这两个边界算"刚走完上一章"，
## 由 is_boundary() 单独处理，不影响 Game 显示下一幕幕号。
static func chapter_of_gate(gate_count: int) -> int:
	if gate_count <= GATE_BOUNDARY[0]:
		return 0
	if gate_count <= GATE_BOUNDARY[1]:
		return 1
	return 2


## 过门后是否正好走完一章。第 10 门不算——那是王座厅，走的是真结局。
static func is_boundary(gate_count: int) -> bool:
	return gate_count == GATE_BOUNDARY[0] or gate_count == GATE_BOUNDARY[1]


## 章末过门后解锁的下一章索引；非边界返回 -1。
static func next_of_gate(gate_count: int) -> int:
	if gate_count == GATE_BOUNDARY[0]:
		return 1
	if gate_count == GATE_BOUNDARY[1]:
		return 2
	return -1
