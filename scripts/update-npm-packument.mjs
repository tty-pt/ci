#!/usr/bin/env node
// Pure Node.js helper for maintaining static npm registry v1 packuments.
//
// Layout on the static HTTP host (e.g. https://tty.pt/npm):
//   /npm/@scope/name           -> static JSON packument (served for /npm/@scope%2fname)
//   /npm/unscoped-name         -> static JSON packument
//   /npm/-/<tgz-basename>      -> tarball produced by `npm pack`
//
// Separating tarballs under `/-/` avoids the POSIX file/directory collision
// between packument `@scope/name` and `@scope/name/-/...`.

import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { basename } from 'node:path';
import { pathToFileURL } from 'node:url';

const NAME_RE = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/;

export function parseSemver(v) {
  const m = /^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$/.exec(String(v).trim());
  if (!m) return null;
  return {
    major: Number(m[1]),
    minor: Number(m[2]),
    patch: Number(m[3]),
    prerelease: m[4] ? m[4].split('.') : [],
  };
}

export function compareSemver(a, b) {
  const pa = parseSemver(a);
  const pb = parseSemver(b);
  if (!pa || !pb) return String(a).localeCompare(String(b));
  if (pa.major !== pb.major) return pa.major - pb.major;
  if (pa.minor !== pb.minor) return pa.minor - pb.minor;
  if (pa.patch !== pb.patch) return pa.patch - pb.patch;
  const ap = pa.prerelease;
  const bp = pb.prerelease;
  if (ap.length === 0 && bp.length === 0) return 0;
  if (ap.length === 0) return 1;
  if (bp.length === 0) return -1;
  const len = Math.max(ap.length, bp.length);
  for (let i = 0; i < len; i++) {
    if (i >= ap.length) return -1;
    if (i >= bp.length) return 1;
    const ai = ap[i];
    const bi = bp[i];
    const an = /^\d+$/.test(ai);
    const bn = /^\d+$/.test(bi);
    if (an && bn) {
      const diff = Number(ai) - Number(bi);
      if (diff !== 0) return diff;
    } else if (an !== bn) {
      return an ? -1 : 1;
    } else if (ai !== bi) {
      return ai < bi ? -1 : 1;
    }
  }
  return 0;
}

export function validatePackageName(name) {
  if (typeof name !== 'string' || !NAME_RE.test(name) || name.includes('..')) {
    throw new Error(`Invalid or unsafe npm package name: ${JSON.stringify(name)}`);
  }
  const parts = name.split('/');
  if (parts.length === 2) {
    return { scope: parts[0], pkg: parts[1], relPath: `${parts[0]}/${parts[1]}` };
  }
  return { scope: '', pkg: parts[0], relPath: parts[0] };
}

export function extractPackageJson(tgzPath) {
  try {
    const raw = execFileSync('tar', ['-xOzf', tgzPath, 'package/package.json'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    return JSON.parse(raw);
  } catch {
    const entries = execFileSync('tar', ['-tzf', tgzPath], { encoding: 'utf8' })
      .split('\n')
      .map((s) => s.trim())
      .filter(Boolean);
    const hit = entries.find((e) => /^[^/]+\/package\.json$/.test(e));
    if (!hit) {
      throw new Error(`No package.json found inside ${tgzPath}`);
    }
    const raw = execFileSync('tar', ['-xOzf', tgzPath, hit], { encoding: 'utf8' });
    return JSON.parse(raw);
  }
}

export function computeTarballDigests(tgzPath) {
  const bytes = readFileSync(tgzPath);
  const shasum = createHash('sha1').update(bytes).digest('hex');
  const integrity = 'sha512-' + createHash('sha512').update(bytes).digest('base64');
  return { shasum, integrity, size: bytes.length };
}

export function mergePackument({ existing, pkgJson, tgzBasename, baseUrl, shasum, integrity, now }) {
  const name = pkgJson.name;
  const version = pkgJson.version;
  const { scope, pkg, relPath } = validatePackageName(name);
  if (typeof version !== 'string' || !version.trim()) {
    throw new Error(`Missing package.json version for ${name}`);
  }
  const ts = now || new Date().toISOString();
  const cleanBase = baseUrl.replace(/\/+$/, '');
  const tarballUrl = `${cleanBase}/-/${tgzBasename}`;

  const doc = existing && typeof existing === 'object' ? structuredClone(existing) : {};
  doc._id = name;
  doc.name = name;
  doc['dist-tags'] = doc['dist-tags'] && typeof doc['dist-tags'] === 'object' ? doc['dist-tags'] : {};
  doc.versions = doc.versions && typeof doc.versions === 'object' ? doc.versions : {};
  doc.time = doc.time && typeof doc.time === 'object' ? doc.time : {};

  const versionEntry = {
    ...pkgJson,
    _id: `${name}@${version}`,
    dist: {
      ...(pkgJson.dist || {}),
      tarball: tarballUrl,
      shasum,
      integrity,
    },
  };
  doc.versions[version] = versionEntry;

  const parsed = parseSemver(version);
  const isPrerelease = Boolean(parsed && parsed.prerelease.length > 0);
  const curLatest = doc['dist-tags'].latest;
  let promotedLatest = false;

  if (isPrerelease) {
    doc['dist-tags'].next = version;
    if (!curLatest) {
      doc['dist-tags'].latest = version;
      promotedLatest = true;
    }
  } else if (!curLatest || compareSemver(version, curLatest) >= 0) {
    doc['dist-tags'].latest = version;
    promotedLatest = true;
  }

  for (const field of ['description', 'homepage', 'repository', 'license', 'keywords', 'author']) {
    if (pkgJson[field] !== undefined && (promotedLatest || doc[field] === undefined)) {
      doc[field] = pkgJson[field];
    }
  }

  if (!doc.time.created) doc.time.created = ts;
  doc.time.modified = ts;
  if (!doc.time[version]) doc.time[version] = ts;

  return {
    packument: doc,
    meta: {
      PKG_NAME: name,
      PKG_VERSION: version,
      PKG_SCOPE: scope,
      PKG_SHORT: pkg,
      PKG_REL: relPath,
      TGZ_NAME: tgzBasename,
      TARBALL_URL: tarballUrl,
      SHASUM: shasum,
      INTEGRITY: integrity,
      LATEST_VERSION: doc['dist-tags'].latest,
    },
  };
}

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    if (!k.startsWith('--')) throw new Error(`Unexpected argument: ${k}`);
    const v = argv[++i];
    if (v === undefined) throw new Error(`Missing value for ${k}`);
    args[k.slice(2)] = v;
  }
  return args;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.tgz || !args['base-url'] || !args.out) {
    console.error('Usage: update-npm-packument.mjs --tgz <file.tgz> --base-url <https://host/npm> --out <packument.json> [--existing <old.json>] [--meta <meta.env>]');
    process.exit(2);
  }

  let existing = null;
  if (args.existing && existsSync(args.existing)) {
    const raw = readFileSync(args.existing, 'utf8').trim();
    if (raw) existing = JSON.parse(raw);
  }

  const pkgJson = extractPackageJson(args.tgz);
  const { shasum, integrity } = computeTarballDigests(args.tgz);
  const { packument, meta } = mergePackument({
    existing,
    pkgJson,
    tgzBasename: basename(args.tgz),
    baseUrl: args['base-url'],
    shasum,
    integrity,
  });

  writeFileSync(args.out, JSON.stringify(packument, null, 2) + '\n', 'utf8');

  if (args.meta) {
    const lines = Object.entries(meta).map(([k, v]) => `${k}=${JSON.stringify(String(v))}`);
    writeFileSync(args.meta, lines.join('\n') + '\n', 'utf8');
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
