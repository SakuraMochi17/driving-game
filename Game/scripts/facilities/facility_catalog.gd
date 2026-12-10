class_name FacilityCatalog
extends Resource
## 施設定義の集合（Phase 9-D）
## ワールド（将来はチャンク）ごとに 1 つの .tres を用意し、`FacilityRegistry.load_catalog()` で登録する。

@export var catalog_id: String = ""
@export var initial_home_id: String = ""
## FacilityDefinition の配列
@export var facilities: Array[Resource] = []


func get_definitions() -> Array[FacilityDefinition]:
	var out: Array[FacilityDefinition] = []
	for res in facilities:
		if res is FacilityDefinition:
			out.append(res as FacilityDefinition)
	return out
