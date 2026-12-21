from pathlib import Path
import subprocess

path = 'buzhidao10068/docs/nodeloc-api-replacement-tasks.md'
head = subprocess.check_output(['git', 'show', 'HEAD:' + path])
working = Path(path).read_bytes().replace(b'\r\n', b'\n')

def bounds(data):
    start = data.index(b'### F-43 ')
    end = data.index(b'\n## 4 ', start)
    return start, end

hs, he = bounds(head)
ws, we = bounds(working)
staged = head[:hs] + working[ws:we] + head[he:]
blob = subprocess.check_output(['git', 'hash-object', '-w', '--stdin'], input=staged).decode().strip()
subprocess.run(['git', 'update-index', '--cacheinfo', '100644,' + blob + ',' + path], check=True)
