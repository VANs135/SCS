class_name CounterPack
extends Resource

## 一个作品的算子图整包：`items` 是「不带扩展名的文件名 → PNG 原始字节」。
##
## 开局 `_load_counters()` 要装上千张 75×75 的算子图。逐张 `load()` 时每张要
## 走一次资源加载 + 一次小文件读取，实测 8.6 ms/张（其中解码只占 0.12 ms），
## 整包只读一个文件、逐张在内存里解码，能把这段从 6.4 s 压到 0.2 s 左右。
## 包由 `tools/bake_counter_pack.gd` 生成；换了算子图要重跑一次。

const PATH_TEMPLATE := "res://assets/counters/pack_%s.res"

@export var items: Dictionary = {}


static func path_for(work_id: String) -> String:
	return PATH_TEMPLATE % work_id