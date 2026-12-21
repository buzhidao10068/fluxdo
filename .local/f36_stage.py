from pathlib import Path
import subprocess

path = 'buzhidao10068/docs/nodeloc-api-replacement-tasks.md'
base = subprocess.check_output(['git', 'show', f'HEAD:{path}']).decode('utf-8')
current = Path(path).read_text(encoding='utf-8')
old = '- [ ] `F-36` 选项投票的权限和显隐规则待独立核对。'
new = next(line for line in current.splitlines() if line.startswith('- [x] `F-36`'))
assert base.count(old) == 1
staged = base.replace(old, new)
start = '### F-36 '
end = '### F-37 '
start_base = staged.index(start)
end_base = staged.index(end, start_base)
start_current = current.index(start)
end_current = current.index(end, start_current)
staged = staged[:start_base] + current[start_current:end_current] + staged[end_base:]
blob = subprocess.check_output(['git', 'hash-object', '-w', '--stdin'], input=staged.encode('utf-8')).decode().strip()
subprocess.run(['git', 'update-index', '--cacheinfo', f'100644,{blob},{path}'], check=True)
