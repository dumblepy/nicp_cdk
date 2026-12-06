discard """
  action: run
  cmd: "nim c --skipUserCfg $file"
"""
# nim c -r --skipUserCfg tests/types/test_candid_vector_api.nim

import std/[tables, unittest]
import ../../src/nicp_cdk/ic_types/candid_types
import ../../src/nicp_cdk/ic_types/candid_funcs
import ../../src/nicp_cdk/ic_types/ic_record
import ../../src/nicp_cdk/ic_types/candid_message/candid_encode
import ../../src/nicp_cdk/ic_types/candid_message/candid_decode

suite "Candid blob accessor":
  let bytes = @[0'u8, 128'u8, 255'u8]

  test "ctBlob and ctVec nat8 accept the same bytes":
    let blob = newCandidBlob(bytes)
    let vec = newCandidVec(bytes)
    check blob.kind == ctBlob
    check vec.kind == ctVec
    check blob.getBlob() == bytes
    check vec.getBlob() == bytes
    check asBlobValue(bytes).getBlob() == bytes
    check candid_funcs.getBlob(vec) == bytes
    check candid_funcs.getBlob(blob) == bytes
    check blob.canConvertToBlob()
    check vec.canConvertToBlob()
    check not blob.isVecNat8()
    check candidValueToCandidRecord(blob).getBlob() == bytes
    check candidValueToCandidRecord(vec).getBlob() == bytes

  test "empty blob and empty vector":
    let blob = newCandidBlob(@[])
    let vec = newCandidVecEmpty()
    check blob.getBlob().len == 0
    check vec.getBlob().len == 0
    check blob.canConvertToBlob()
    check vec.canConvertToBlob()
    check vec.getItems().len == 0
    expect ValueError:
      discard blob.getItems()

  test "reject mixed and wrong element kinds or unrelated values":
    let mixed = newCandidVec(@[newCandidNat8(0'u8), newCandidNat(1'u)])
    let wrong = newCandidVec(@[newCandidValue(1'u16)])
    let textVec = newCandidVec(@[newCandidText("not a byte")])
    for invalid in @[mixed, wrong, textVec, newCandidNat8(1'u8), newCandidNull()]:
      check not invalid.canConvertToBlob()
      expect ValueError:
        discard invalid.getBlob()

  test "decoded vec nat8 and decoded blob":
    for original in @[newCandidVec(bytes), newCandidBlob(bytes)]:
      let decoded = decodeCandidMessage(encodeCandidMessage(@[original]))
      check decoded.values.len == 1
      let value = decoded.values[0]
      check value.kind == ctVec
      check value.getBlob() == bytes
      check value.getItems().len == bytes.len
      check candidValueToCandidRecord(value).getBlob() == bytes
    let empty = decodeCandidMessage(encodeCandidMessage(@[newCandidBlob(@[])]))
    check empty.values[0].getBlob().len == 0

suite "Candid record vector access":
  test "nested vector via literal and decoded hash keys":
    let event = newCRecordEmpty()
    event["name"] = newCandidText("transfer")
    let root = newCRecordEmpty()
    root["events"] = newCandidVec(@[newCandidRecord(event)])

    let events: CandidRecord = root["events"]
    check events.kind == ckArray
    let rows: seq[CandidRecord] = events.getArray()
    check rows.len == 1
    check rows[0]["name"].getStr() == "transfer"

    let vector = recordToCandidValue(events)
    check vector.kind == ctVec
    let items: seq[CandidValue] = vector.getItems()
    check items.len == 1
    check items[0].kind == ctRecord
    let converted = candidValueToCandidRecord(vector)
    check converted.kind == ckArray
    check converted.getArray()[0]["name"].getStr() == "transfer"

    let decoded = decodeCandidMessage(encodeCandidMessage(@[recordToCandidValue(root)]))
    check decoded.values.len == 1
    let decodedRoot = candidValueToCandidRecord(decoded.values[0])
    let hashKey = $candidHash("events")
    check decodedRoot.fields.hasKey(hashKey)
    check not decodedRoot.fields.hasKey("events")
    for key in @["events", hashKey]:
      let decodedEvents: CandidRecord = decodedRoot[key]
      check decodedEvents.kind == ckArray
      let decodedRows = decodedEvents.getArray()
      check decodedRows.len == 1
      check decodedRows[0]["name"].getStr() == "transfer"
      check decodedRows[0][$candidHash("name")].getStr() == "transfer"
