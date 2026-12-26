const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '.fixtures', 'video-quality');
const types = {'.m3u8': 'application/vnd.apple.mpegurl', '.ts': 'video/mp2t', '.mp4': 'video/mp4'};

function serve(req, res) {
  const uri = new URL(req.url, 'http://localhost').pathname;
  const name = uri.replace(/^\/(?:nested\/)?/, '');
  res.on('finish', () => console.log(req.method, uri, res.statusCode));
  res.setHeader('Cache-Control', 'no-store');
  function reply(code, text = '') {
    res.writeHead(code);
    res.end(text);
  }
  if (name === 'redirect.m3u8') {
    res.setHeader('Location', '/nested/master.m3u8');
    return reply(302);
  }
  if (name === '403/index.m3u8') return reply(403);
  if (name === 'html/index.m3u8') {
    res.setHeader('Content-Type','text/html');
    return reply(200, '<html>fixture</html>');
  }
  const file = name.replace(/^(404|slow)\/index\.m3u8$/, '720/index.m3u8')
    .replace(/^slow\//, '720/');
  if (!/^(?:(?:480|720|1080)\/)?[a-z0-9]+\.(?:ts|mp4|m3u8)$/.test(file)) return reply(404);
  const full = path.join(root, file);
  const size = fs.statSync(full, {throwIfNoEntry:false})?.size;
  if (!size) return reply(404);
  const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/);
  const start = range ? Number(range[1]) : 0;
  const end = Math.min(Number(range?.[2] || size - 1), size - 1);
  res.setHeader('Accept-Ranges','bytes');
  if (start > end) {
    res.setHeader('Content-Range', 'bytes */' + size);
    return reply(416);
  }
  function send() {
    if (res.destroyed) return;
    res.setHeader('Content-Type', types[path.extname(file)]);
    res.setHeader('Content-Length', end - start + 1);
    if (range) res.setHeader('Content-Range', `bytes ${start}-${end}/${size}`);
    res.writeHead(range ? 206 : 200);
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(full,{start,end}).on('error', () => res.destroy()).pipe(res);
  }
  if (name === 'slow/index.m3u8') setTimeout(send, 3000);
  else send();
}

module.exports = serve;
if (require.main === module) {
  http.createServer(serve).listen(18769, '127.0.0.1', () =>
    console.log('Quality fixtures http://127.0.0.1:18769/master.m3u8'));
}
