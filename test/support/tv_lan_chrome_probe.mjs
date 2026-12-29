import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash, X509Certificate } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:https';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const [chrome, endpoint, pin] = process.argv.slice(2);
const scratch = await mkdtemp(join(tmpdir(), 'bga-tv-chrome-'));
const key = join(scratch, 'key.pem');
const cert = join(scratch, 'cert.pem');
let pageServer;
let chromeProcess;
let devtools;

try {
  const config = join(scratch, 'openssl.cnf');
  await writeFile(config, '[req]\ndistinguished_name=dn\n[dn]\n');
  execFileSync('openssl', [
    'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
    '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1',
    '-config', config, '-keyout', key, '-out', cert,
  ], { stdio: 'ignore' });
  const certificate = await readFile(cert);
  const spki = createHash('sha256').update(new X509Certificate(certificate)
    .publicKey.export({ type: 'spki', format: 'der' })).digest('base64');
  pageServer = createServer({ key: await readFile(key), cert: certificate }, (_, res) => {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end('<!doctype html><title>TV LAN probe</title><button>Connect TV</button>');
  });
  await new Promise(resolve => pageServer.listen(18443, '127.0.0.1', resolve));
  const serverAddress = `127.0.0.1:${pageServer.address().port}`;
  const origin = `https://${serverAddress}`;
  chromeProcess = spawn(chrome, [
    '--headless=new', '--remote-debugging-port=0', '--no-first-run',
    `--user-data-dir=${scratch}`,
    `--ignore-certificate-errors-spki-list=${spki}`,
    `--ip-address-space-overrides=${serverAddress}=public`,
    'about:blank',
  ], { stdio: 'ignore', windowsHide: true });

  let port;
  for (let attempt = 0; attempt < 100 && !port; attempt++) {
    try { port = (await readFile(join(scratch, 'DevToolsActivePort'), 'utf8')).split('\n')[0].trim(); }
    catch { await delay(100); }
  }
  assert(port, 'Chrome DevTools did not start');
  const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
  devtools = new WebSocket(targets.find(target => target.type === 'page').webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    devtools.addEventListener('open', resolve, { once: true });
    devtools.addEventListener('error', reject, { once: true });
  });
  const pending = new Map();
  let id = 0;
  devtools.addEventListener('message', event => {
    const response = JSON.parse(event.data);
    const task = pending.get(response.id);
    if (!task) return;
    pending.delete(response.id);
    clearTimeout(task.timeout);
    if (response.error) task.reject(new Error(response.error.message));
    else task.resolve(response.result);
  });
  const call = (method, params = {}) => new Promise((resolve, reject) => {
    const requestId = ++id;
    const timeout = setTimeout(() => {
      pending.delete(requestId);
      reject(new Error(`Chrome command timed out: ${method}`));
    }, 10000);
    pending.set(requestId, { resolve, reject, timeout });
    devtools.send(JSON.stringify({ id: requestId, method, params }));
  });
  const run = async (expression) => {
    const result = await call('Runtime.evaluate', {
      expression, awaitPromise: true, returnByValue: true, userGesture: true,
    });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description);
    return result.result.value;
  };
  await call('Page.enable');
  await call('Page.navigate', { url: origin });
  for (let attempt = 0; attempt < 50; attempt++) {
    if ((await run('location.origin')) === origin) break;
    await delay(100);
  }
  assert.equal(await run('isSecureContext'), true);

  const probe = async (address, code, expectOpen) => {
    const socket = new WebSocket(address);
    const opened = await new Promise(resolve => {
      const timeout = setTimeout(() => resolve('timeout'), 4500);
      function finish(result) { clearTimeout(timeout); resolve(result); }
      socket.onopen = () => finish('open');
      socket.onerror = () => finish('blocked');
    });
    if (!expectOpen || opened !== 'open') {
      socket.close();
      return { opened };
    }
    let rpcId = 0;
    async function rpc(method, params) {
      const requestId = ++rpcId;
      return new Promise((resolve, reject) => {
        const timeout = setTimeout(() => reject(new Error(method + ' timed out')), 3000);
        socket.onmessage = ({ data }) => {
          const response = JSON.parse(data);
          if (response.id !== requestId) return;
          clearTimeout(timeout);
          if (response.error) reject(new Error(response.error.message));
          else resolve(response.result);
        };
        socket.send(JSON.stringify({ jsonrpc: '2.0', id: requestId, method, params }));
      });
    }
    const hello = await rpc('tv.hello', { version: 1 });
    await rpc('tv.pair', { code });
    const result = await rpc('tv.key', { key: 'right' });
    socket.close();
    return { opened, deviceId: hello.deviceId, accepted: result.accepted };
  };
  const invoke = (allowed) => run(`(${probe})(${JSON.stringify(endpoint)},${JSON.stringify(pin)},${allowed})`);
  const permission = { name: 'local-network' };
  await call('Browser.setPermission', { permission, setting: 'denied', origin });
  assert.deepEqual(await invoke(false), { opened: 'blocked' });
  await call('Browser.setPermission', { permission, setting: 'granted', origin });
  assert.deepEqual(await invoke(true), {
    opened: 'open', deviceId: 'bcdc524f-a5f7-467e-b50a-d7c4b459bfe4', accepted: true,
  });
  console.log('Chrome denied LNA, then paired and sent a key after granting LNA.');
} finally {
  devtools?.close();
  pageServer?.close();
  if (chromeProcess && chromeProcess.exitCode === null) {
    const ended = new Promise(resolve => chromeProcess.once('exit', resolve));
    chromeProcess.kill();
    await Promise.race([ended, delay(1500)]);
  }
  assert.equal(dirname(resolve(scratch)).toLowerCase(), resolve(tmpdir()).toLowerCase());
  assert(basename(scratch).startsWith('bga-tv-chrome-'));
  await rm(scratch, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
}
