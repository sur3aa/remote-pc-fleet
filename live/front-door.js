// Stands in for Cloudflare in the live test. It does the three things the design depends on:
//   1. asks for a login on every path except the ones in the bypass list
//   2. shows agents its own certificate, not the server's
//   3. drops a connection that has been quiet for 100 seconds
// Usage: node front-door.js <folder>   The folder holds door.pfx and door.json, and gets door.log.
const fs = require('fs'), http = require('http'), https = require('https'), net = require('net'), path = require('path');
const dir = process.argv[2], settings = () => JSON.parse(fs.readFileSync(path.join(dir, 'door.json'), 'utf8'));
const { port, server, idleSeconds, passphrase } = settings();
const log = (...a) => fs.appendFileSync(path.join(dir, 'door.log'), [new Date().toISOString(), ...a].join(' ') + '\n');
const LOGIN = 'https://team.cloudflareaccess.com/cdn-cgi/access/login';

// Read on every request, so the test can widen the bypass while this is running.
const needsLogin = url => { const p = url.split('?')[0], b = settings().bypass; return !b.includes('*') && !b.includes(p); };

const door = https.createServer({ pfx: fs.readFileSync(path.join(dir, 'door.pfx')), passphrase }, (req, res) => {
  if (needsLogin(req.url)) { res.writeHead(302, { location: LOGIN }); return res.end(); }
  const out = http.request({ host: '127.0.0.1', port: server, path: req.url, method: req.method, headers: req.headers }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
  out.on('error', () => { if (!res.headersSent) res.writeHead(502); res.end(); });
  req.pipe(out);
});

door.on('upgrade', (req, client, head) => {
  const where = req.url.split('?')[0];
  if (needsLogin(req.url)) return client.end(`HTTP/1.1 302 Found\r\nLocation: ${LOGIN}\r\nConnection: close\r\n\r\n`);
  const up = net.connect(server, '127.0.0.1', () => {
    const headers = []; for (let i = 0; i < req.rawHeaders.length; i += 2) headers.push(`${req.rawHeaders[i]}: ${req.rawHeaders[i + 1]}`);
    up.write(`GET ${req.url} HTTP/1.1\r\n${headers.join('\r\n')}\r\n\r\n`); up.write(head);
    client.pipe(up); up.pipe(client); log('open', where);
  });
  let timer, over = false;
  const end = why => { if (over) return; over = true; clearTimeout(timer); log('close', where, why); client.destroy(); up.destroy(); };
  const heard = () => { clearTimeout(timer); timer = setTimeout(() => end('idle'), idleSeconds * 1000); };
  for (const s of [client, up]) { s.on('data', heard); s.on('error', () => end('error')); s.on('close', () => end('ended')); }
  heard();
});
door.listen(port, '127.0.0.1', () => log('ready'));
