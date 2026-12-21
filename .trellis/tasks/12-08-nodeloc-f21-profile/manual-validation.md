# F21 网页手动验收

本地自动化已使用模拟响应验证。以下操作会修改当前登录账号的公开资料，请使用自己的测试账号。打开 https://www.nodeloc.com 并登录，在该站点页面按 F12 打开 Console；不要提供 Cookie、Bearer 或完整 `/me` 响应。网页验证覆盖 API 契约，不代表 Flutter Web 或原生界面已通过验收。

先粘贴以下脚本。它只读取资料并在当前页面内存中备份四个字段，输出仅含字段可读性。不要刷新或关闭页面，直到恢复完成。如果浏览器阻止粘贴，可在 DevTools Sources 的 Snippets 中新建片段运行。

```js
window.f21 = await (async () => {
  if (location.origin !== 'https://www.nodeloc.com') throw Error('请在 NodeLoc 主站运行');
  const fields = { name: 'name', bio: 'bio_raw', website: 'website', location: 'location' };
  const request = async (method, body) => {
    const response = await fetch('/api/v1/me', {
      method, credentials: 'same-origin', cache: 'no-store',
      headers: body ? { 'Content-Type': 'application/json' } : {},
      ...(body ? { body: JSON.stringify(body) } : {}),
    });
    if (!response.ok) throw Error(`${method} /me: HTTP ${response.status}；停止操作`);
    return response.json();
  };
  const read = async () => {
    const { user } = await request('GET');
    if (!user || !Number.isInteger(user.id)) throw Error('本人资料响应异常');
    const values = {};
    for (const [write, key] of Object.entries(fields)) {
      if (typeof user[key] !== 'string') throw Error(`${key} 缺失或不是字符串，停止写入`);
      values[write] = user[key];
    }
    return { id: user.id, values };
  };
  const original = await read();
  let expected = { ...original.values };
  let pending = false;
  let uncertain = false;
  const write = async (patch) => {
    if (pending || uncertain) throw Error('已有请求或上次写入结果不明，请停止并反馈');
    pending = true;
    try {
      const current = await read();
      if (current.id !== original.id) throw Error('账号已切换，停止');
      for (const key of Object.keys(fields)) {
        if (current.values[key] !== expected[key]) throw Error('资料已在其他页面变化，停止以避免覆盖');
      }
      const payload = { ...current.values, ...patch };
      uncertain = true;
      await request('PUT', payload);
      const after = await read();
      if (after.id !== original.id) throw Error('回读账号不符，停止');
      const checks = Object.fromEntries(Object.keys(fields).map(key => [key, after.values[key] === payload[key]]));
      console.table(checks);
      if (Object.values(checks).some(ok => !ok)) throw Error('字段回读不一致，停止并反馈');
      expected = after.values;
      uncertain = false;
      return '四字段均与完整提交值一致';
    } finally { pending = false; }
  };
  console.table(Object.fromEntries(Object.keys(fields).map(key => [key, true])));
  return {
    changeName: () => write({ name: original.values.name === 'F21验收' ? 'F21验证' : 'F21验收' }),
    clearBio: () => write({ bio: '' }),
    restore: () => write(original.values),
  };
})();
```

然后逐条运行；每条都成功才进入下一条：

1. `await f21.changeName()`：仅改名称，四个检查都应为 `true`，意味着其他三项没有被清空。
2. `await f21.clearBio()`：显式清空简介，四个检查都应为 `true`。
3. `await f21.restore()`：恢复备份的四项资料，四个检查都应为 `true`。
4. 回到网站资料页确认恢复，再关闭该页面以释放内存备份。

如果出现 HTTP 错误、字段缺失、回读不一致、robots 拒绝或验证码，立即停止。只反馈操作名称、HTTP 状态及四个布尔检查结果；不要复制 Network 的请求头或完整个人资料。写入后回读失败时不要重复执行 PUT，先保留页面和备份，反馈错误以便确定恢复步骤。
