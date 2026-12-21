from pathlib import Path
import subprocess


def git(*args):
    return subprocess.check_output(["git", *args])


def stage(path, content):
    target = Path(".local/f40-commit") / Path(path).name
    target.write_bytes(content.encode("utf-8"))
    blob = git("hash-object", "-w", str(target)).decode().strip()
    subprocess.run(["git", "update-index", "--cacheinfo", f"100644,{blob},{path}"], check=True)


staged = git("diff", "--cached", "--name-only").decode("utf-8").splitlines()
assert "test/services/nodeloc/nodeloc_nodes_service_test.dart" not in staged
assert not any(p.endswith("/docs/nodeloc-api-replacement-tasks.md") for p in staged)
test_path = "test/services/nodeloc/nodeloc_nodes_service_test.dart"
base = git("show", f"HEAD:{test_path}").decode("utf-8")
current = Path(test_path).read_text(encoding="utf-8")
anchor = "import 'package:fluxdo/models/nodeloc_node_detail.dart';\n"
assert base.count(anchor) == 1
base = base.replace(anchor, anchor + "import 'package:fluxdo/models/nodeloc_node_notification.dart';\n")
start = current.index("void main() {\n") + len("void main() {\n")
end = current.index("  test('主题操作权限只接受明确允许，读取成功不授予写入权限'", start)
assert current[start:end].count("  test('") == 3
base = base.replace("void main() {\n", "void main() {\n" + current[start:end], 1)
stage(test_path, base)

docs = [p for p in git("ls-files").decode("utf-8").splitlines() if p.endswith("/docs/nodeloc-api-replacement-tasks.md")]
assert len(docs) == 1, docs
doc_path = docs[0]
base = git("show", f"HEAD:{doc_path}").decode("utf-8")
current = Path(doc_path).read_text(encoding="utf-8")
start_marker = "### F-40 · 节点通知等级\n"
end_marker = "### F-41 · 主题关注级别\n"
start = base.index(start_marker)
end = base.index(end_marker, start)
current_start = current.index(start_marker)
current_end = current.index(end_marker, current_start)
stage(doc_path, base[:start] + current[current_start:current_end] + base[end:])
print("Staged F40-only test and migration checklist:", test_path, doc_path, sep="\n")
