#!/usr/bin/env node
// Standalone unit & end-to-end tests for scripts/update-npm-packument.mjs.

import assert from 'node:assert/strict';
import http from 'node:http';
import { execFile as execFileCb, execFileSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import {
  compareSemver,
  mergePackument,
  validatePackageName,
} from './update-npm-packument.mjs';

const execFile = promisify(execFileCb);

const SCRIPT = new URL('./update-npm-packument.mjs', import.meta.url).pathname;

// 1. Semver comparison tests
assert.ok(compareSemver('1.8.0', '1.7.1') > 0);
assert.ok(compareSemver('1.7.1', '1.8.0') < 0);
assert.equal(compareSemver('1.8.0', '1.8.0'), 0);
assert.ok(compareSemver('2.0.0', '1.99.99') > 0);
assert.ok(compareSemver('1.8.0', '1.8.0-rc.1') > 0);
assert.ok(compareSemver('1.8.0-rc.2', '1.8.0-rc.1') > 0);
assert.ok(compareSemver('1.8.0-beta.10', '1.8.0-beta.2') > 0);

// 2. Package name validation (scoped, unscoped, traversal rejection)
assert.deepEqual(validatePackageName('@tty-pt/stele'), {
  scope: '@tty-pt',
  pkg: 'stele',
  relPath: '@tty-pt/stele',
});
assert.deepEqual(validatePackageName('stele-cli'), {
  scope: '',
  pkg: 'stele-cli',
  relPath: 'stele-cli',
});
assert.throws(() => validatePackageName('../etc/passwd'));
assert.throws(() => validatePackageName('@tty-pt/../../evil'));
assert.throws(() => validatePackageName(''));

// 3. Multi-version merge + latest non-regression + prerelease handling
const first = mergePackument({
  existing: null,
  pkgJson: { name: '@tty-pt/stele', version: '1.8.0', description: 'v1.8' },
  tgzBasename: 'tty-pt-stele-1.8.0.tgz',
  baseUrl: 'https://tty.pt/npm/',
  shasum: 'aaaa',
  integrity: 'sha512-aaaa',
  now: '2026-11-30T16:00:00.000Z',
});
assert.equal(first.packument['dist-tags'].latest, '1.8.0');
assert.equal(first.packument.versions['1.8.0'].dist.tarball, 'https://tty.pt/npm/-/tty-pt-stele-1.8.0.tgz');

// Publishing an older maintenance patch must preserve latest=1.8.0
const backport = mergePackument({
  existing: first.packument,
  pkgJson: { name: '@tty-pt/stele', version: '1.7.2', description: 'backport' },
  tgzBasename: 'tty-pt-stele-1.7.2.tgz',
  baseUrl: 'https://tty.pt/npm',
  shasum: 'bbbb',
  integrity: 'sha512-bbbb',
  now: '2026-11-30T16:05:00.000Z',
});
assert.equal(backport.packument['dist-tags'].latest, '1.8.0');
assert.equal(backport.packument.description, 'v1.8');
assert.ok(backport.packument.versions['1.7.2']);
assert.ok(backport.packument.versions['1.8.0']);
assert.equal(backport.packument.time.created, '2026-11-30T16:00:00.000Z');
assert.equal(backport.packument.time.modified, '2026-11-30T16:05:00.000Z');

// Publishing a prerelease sets dist-tags.next without clobbering latest
const pre = mergePackument({
  existing: backport.packument,
  pkgJson: { name: '@tty-pt/stele', version: '2.0.0-rc.1', description: 'rc' },
  tgzBasename: 'tty-pt-stele-2.0.0-rc.1.tgz',
  baseUrl: 'https://tty.pt/npm',
  shasum: 'cccc',
  integrity: 'sha512-cccc',
  now: '2026-11-30T16:10:00.000Z',
});
assert.equal(pre.packument['dist-tags'].latest, '1.8.0');
assert.equal(pre.packument['dist-tags'].next, '2.0.0-rc.1');

// 4. End-to-end CLI + real `npm install` + `npm view` against an axil-like HTTP server
const work = mkdtempSync(join(tmpdir(), 'ttypt-npm-test-'));
try {
  const pkgSrc = join(work, 'pkg-src');
  mkdirSync(pkgSrc, { recursive: true });
  writeFileSync(
    join(pkgSrc, 'package.json'),
    JSON.stringify({ name: '@tty-pt/e2e-demo', version: '1.8.0', main: 'index.js', description: 'e2e test' }, null, 2),
  );
  writeFileSync(join(pkgSrc, 'index.js'), 'module.exports = { answer: 180 };\n');
  execFileSync('npm', ['pack', '--pack-destination', work], { cwd: pkgSrc, stdio: 'ignore' });
  const tgz = join(work, 'tty-pt-e2e-demo-1.8.0.tgz');

  const htdocs = join(work, 'htdocs');
  mkdirSync(join(htdocs, 'npm', '@tty-pt'), { recursive: true });
  mkdirSync(join(htdocs, 'npm', '-'), { recursive: true });
  copyFileSync(tgz, join(htdocs, 'npm', '-', 'tty-pt-e2e-demo-1.8.0.tgz'));

  const srv = http.createServer((req, res) => {
    const decoded = decodeURIComponent(req.url || '/').replace(/^\/+/, '');
    const full = join(htdocs, decoded);
    try {
      const data = readFileSync(full);
      // Deliberately return application/octet-stream to mirror axil extensionless static files
      res.writeHead(200, { 'Content-Type': 'application/octet-stream', 'Content-Length': data.length });
      res.end(data);
    } catch {
      res.writeHead(404);
      res.end('Not found');
    }
  });

  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
  const { port } = srv.address();
  const baseUrl = `http://127.0.0.1:${port}/npm`;

  const packOut = join(htdocs, 'npm', '@tty-pt', 'e2e-demo');
  const metaOut = join(work, 'meta.env');
  execFileSync(process.execPath, [
    SCRIPT,
    '--tgz', tgz,
    '--base-url', baseUrl,
    '--out', packOut,
    '--meta', metaOut,
  ]);

  const metaText = readFileSync(metaOut, 'utf8');
  assert.match(metaText, /PKG_NAME="@tty-pt\/e2e-demo"/);
  assert.match(metaText, /PKG_REL="@tty-pt\/e2e-demo"/);
  assert.match(metaText, /PKG_VERSION="1\.8\.0"/);

  const consumer = join(work, 'consumer');
  mkdirSync(consumer, { recursive: true });
  writeFileSync(join(consumer, '.npmrc'), `@tty-pt:registry=${baseUrl}/\n`);
  await execFile('npm', ['init', '-y'], { cwd: consumer });
  await execFile('npm', ['install', '@tty-pt/e2e-demo', '--cache', join(work, 'npm-cache')], {
    cwd: consumer,
  });

  const loaded = execFileSync(process.execPath, ['-e', "console.log(JSON.stringify(require('@tty-pt/e2e-demo')))"], {
    cwd: consumer,
    encoding: 'utf8',
  }).trim();
  assert.equal(loaded, '{"answer":180}');

  const { stdout: viewedOut } = await execFile('npm', ['view', '@tty-pt/e2e-demo', 'version', '--registry', `${baseUrl}/`], {
    cwd: consumer,
    encoding: 'utf8',
  });
  assert.equal(viewedOut.trim(), '1.8.0');

  srv.closeAllConnections?.();
  await new Promise((resolve) => srv.close(resolve));
  console.log('PASS: update-npm-packument unit & e2e npm install/view tests');
} finally {
  rmSync(work, { recursive: true, force: true });
}
