const assert = require('node:assert/strict');
const http = require('node:http');
const test = require('node:test');
const serve = require('./quality-server.cjs');

test('quality manifests, redirects, failures and byte ranges', async t => {
  const server = http.createServer(serve);
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const base = 'http://127.0.0.1:' + server.address().port + '/';
  const redirect = await fetch(base + 'redirect.m3u8');
  assert.equal(redirect.url, base + 'nested/master.m3u8');
  const master = await redirect.text();
  for (const height of [1080,720,480]) {
    assert.ok(master.includes(height + '/index.m3u8'));
    const child = await fetch(new URL(height + '/index.m3u8',redirect.url));
    assert.match(await child.text(), /#EXT-X-ENDLIST/);
  }
  assert.equal((await fetch(base + '403/index.m3u8')).status,403);
  assert.match(await (await fetch(base + 'html/index.m3u8')).text(), /<html>/);
  const missing = await fetch(base + '404/index.m3u8');
  const segment = (await missing.text()).split('\n').find(s => s.endsWith('.ts'));
  assert.equal((await fetch(new URL(segment,missing.url))).status,404);
  assert.match(await (await fetch(base + 'audio.m3u8')).text(), /#EXT-X-MEDIA:TYPE=AUDIO/);
  const range = await fetch(base + 'chart.mp4',{headers:{Range:'bytes=20-29'}});
  assert.equal(range.status,206);
  assert.equal((await range.arrayBuffer()).byteLength,10);
});
