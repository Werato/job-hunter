"""Validate release workflow exports without Docker or external services."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
workflows = [json.loads(p.read_text()) for p in sorted((root / "workflows").glob("*.json"))]
ids = {w["id"] for w in workflows}
assert len(workflows) == len(ids) == 5
postgres_count = 0
for workflow in workflows:
    assert not workflow["active"]
    assert not workflow.get("pinData")
    names = {node["name"] for node in workflow["nodes"]}
    assert len(names) == len(workflow["nodes"])
    for source, outputs in workflow["connections"].items():
        assert source in names
        for branches in outputs.values():
            assert all(edge["node"] in names for branch in branches for edge in branch)
    for node in workflow["nodes"]:
        assert not node.get("credentials")
        if node["type"].endswith(".postgres"):
            postgres_count += 1
        if node["type"].endswith(".scheduleTrigger"):
            assert node["disabled"]
        if node["type"].endswith(".executeWorkflow"):
            assert node["parameters"]["workflowId"]["value"] in ids
assert postgres_count == 16
print("Five inactive workflows, valid references, and 16 PostgreSQL bindings to provision.")
