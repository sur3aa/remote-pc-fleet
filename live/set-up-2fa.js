// Does what the dashboard does when someone scans the QR code: asks the server for a secret, works
// out the six digits an authenticator app would show, and sends them back.
// Usage: node set-up-2fa.js <folder with node_modules> <port> <user> <password>
const [, , folder, port, user, password] = process.argv;
const load = require('module').createRequire(require('path').join(folder, 'package.json'));
const WebSocket = load('ws'), otplib = load('otplib');
const base64 = text => Buffer.from(text).toString('base64');
const socket = new WebSocket(`ws://127.0.0.1:${port}/control.ashx`, { headers: { 'x-meshauth': `${base64(user)},${base64(password)}` } });
const stop = (text, code) => { console.log(text); process.exit(code); };
socket.on('open', () => socket.send(JSON.stringify({ action: 'otpauth-request' })));
socket.on('message', raw => {
  const m = JSON.parse(raw);
  if (m.action === 'otpauth-request') {
    if (!m.secret) stop(`refused: ${m.err}`, 1);
    socket.send(JSON.stringify({ action: 'otpauth-setup', secret: m.secret, token: otplib.generateSync({ secret: m.secret }) }));
  }
  if (m.action === 'otpauth-setup') stop(m.success ? 'done' : 'the code was refused', m.success ? 0 : 1);
});
socket.on('error', e => stop(e.message, 1));
setTimeout(() => stop('no answer', 1), 20000);
