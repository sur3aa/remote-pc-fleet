// Signs in to MeshCentral with a name and password, like a person would, and prints "asks" if the
// dashboard then insists on setting up 2FA, or "lets in" if it doesn't.
// Usage: node sign-in.js <port> <user> <password>
const http = require('http');
const [, , port, username, password] = process.argv, cookies = {};
const send = (method, body = '') => new Promise((done, fail) => {
  const headers = { cookie: Object.entries(cookies).map(c => c.join('=')).join('; ') };
  if (body) Object.assign(headers, { 'content-type': 'application/x-www-form-urlencoded', 'content-length': Buffer.byteLength(body) });
  http.request({ host: '127.0.0.1', port, path: '/', method, headers }, r => {
    for (const c of r.headers['set-cookie'] || []) { const [name, ...value] = c.split(';')[0].split('='); cookies[name] = value.join('='); }
    let page = ''; r.on('data', d => page += d); r.on('end', () => done(page));
  }).on('error', fail).end(body);
});
(async () => {
  await send('GET');
  await send('POST', new URLSearchParams({ action: 'login', username, password }).toString());
  const found = (await send('GET')).match(/features = parseInt\('(\d+)'/);
  // The sign-in page has 0 here, so anything else means we're in. 0x40000 is MeshCentral's "force 2FA" flag.
  if (!found || found[1] === '0') { console.log('not signed in'); process.exit(1); }
  console.log(Number(found[1]) & 0x40000 ? 'asks' : 'lets in');
})();
