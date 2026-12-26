#!/usr/bin/env python3
"""Compile the real bulk edit methods with a small observable AppState fixture."""

from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = Path(os.environ.get("YAAM_APP_STATE_SOURCE", root / "YAAM/AppState.swift")).read_text()


def method(signature: str) -> str:
    start = source.index(signature)
    brace = source.index("{", start)
    depth = 0
    for offset in range(brace, len(source)):
        if source[offset] == "{":
            depth += 1
        elif source[offset] == "}":
            depth -= 1
            if depth == 0:
                return source[start : offset + 1]
    raise ValueError(f"Unclosed method: {signature}")


swift = '''
import Foundation

struct QSORecordModel {
    let id: UUID
    var index: Int
    var fields: [String: String]
    subscript(_ key: String) -> String { fields[key] ?? "" }
}

final class AppState {
    var qsoRecords: [QSORecordModel] = [] { didSet { publications += 1 } }
    var publications = 0
    var tableHeaders = ["CALL", "TEMP"]
    var selectedRecordIDs = Set<UUID>()
    func createDestructiveCheckpointIfNeeded(reason: String) -> Bool { true }
    func appendLog(_ message: String) {}
    func autoSaveActiveWorkspace(allowEmptyReplacement: Bool = false,
                                 replaceMissingRecords: Bool = false) {}
''' + method("    func deleteColumn(header: String) {") + "\n" + method("    func deleteRecord(id: UUID) {") + '''
}

let state = AppState()
let count = 10_000
state.qsoRecords = (0..<count).map { index in
    QSORecordModel(id: UUID(), index: index + 1,
                   fields: ["CALL": "TEST", "TEMP": "value"])
}
state.publications = 0
state.deleteColumn(header: "TEMP")
precondition(state.publications == 1, "Deleting a column must publish one log snapshot")
precondition(state.qsoRecords.allSatisfy { $0.fields["TEMP"] == nil })

let removedID = state.qsoRecords[0].id
state.publications = 0
state.deleteRecord(id: removedID)
precondition(state.publications == 1, "Deleting a QSO must publish one log snapshot")
precondition(state.qsoRecords.count == count - 1)
precondition(state.qsoRecords.enumerated().allSatisfy { $0.element.index == $0.offset + 1 })
print("Bulk QSO edits published once each across \\(count) records")
'''

with tempfile.TemporaryDirectory() as directory:
    path = Path(directory)
    (path / "main.swift").write_text(swift)
    subprocess.run(["swiftc", str(path / "main.swift"), "-o", str(path / "regression")], check=True)
    subprocess.run([str(path / "regression")], check=True)
