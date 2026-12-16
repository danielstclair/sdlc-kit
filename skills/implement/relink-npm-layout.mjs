#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { execFileSync } from "node:child_process";

const cwd = path.resolve(process.argv[2] ?? process.cwd());
const lock = JSON.parse(fs.readFileSync(path.join(cwd, "package-lock.json"), "utf8")).packages;
const source = path.join(cwd, "node_modules");
const staging = path.join(cwd, "node_modules.relink");
const retired = path.join(cwd, "node_modules.bun");

const cloneFlags = process.platform === "darwin" ? ["-cRP"] : ["--reflink=auto", "-RP"];
const nameOf = (key, meta) => meta.name || key.slice(key.lastIndexOf("node_modules/") + "node_modules/".length);

function indexInstalled(dir, index = new Map()) {
  if (!fs.existsSync(dir)) return index;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (!entry.isDirectory() || entry.name.startsWith(".")) continue;
    const full = path.join(dir, entry.name);
    if (entry.name.startsWith("@")) {
      indexInstalled(full, index);
      continue;
    }
    try {
      const pkg = JSON.parse(fs.readFileSync(path.join(full, "package.json"), "utf8"));
      const id = `${pkg.name}@${pkg.version}`;
      if (!index.has(id)) index.set(id, full);
    } catch {}
    indexInstalled(path.join(full, "node_modules"), index);
  }
  return index;
}

function clonePackage(from, to) {
  fs.mkdirSync(to, { recursive: true });
  const entries = fs.readdirSync(from).filter((entry) => entry !== "node_modules").map((entry) => path.join(from, entry));
  if (entries.length) execFileSync("cp", [...cloneFlags, ...entries, to]);
}

function linkBins(key, meta) {
  if (!meta.bin) return;
  const bins = typeof meta.bin === "string" ? { [nameOf(key, meta).split("/").pop()]: meta.bin } : meta.bin;
  const parentModules = key.slice(0, key.lastIndexOf("node_modules/") + "node_modules".length);
  const binDir = path.join(staging, parentModules.replace(/^node_modules/, ""), ".bin");
  fs.mkdirSync(binDir, { recursive: true });
  for (const [bin, rel] of Object.entries(bins)) {
    const target = path.join(staging, key.replace(/^node_modules/, ""), rel);
    const link = path.join(binDir, bin);
    fs.rmSync(link, { force: true });
    fs.symlinkSync(path.relative(binDir, target), link);
    if (fs.existsSync(target)) fs.chmodSync(target, fs.statSync(target).mode | 0o111);
  }
}

const installed = indexInstalled(source);
const entries = Object.entries(lock)
  .filter(([key]) => key.startsWith("node_modules/"))
  .sort(([a], [b]) => a.length - b.length);

fs.rmSync(staging, { recursive: true, force: true });
fs.mkdirSync(staging);

const packDir = fs.mkdtempSync(path.join(os.tmpdir(), "relink-pack-"));
const packed = new Map();

function fetchFromRegistry(id, meta, dest) {
  if (!packed.has(id)) {
    try {
      const [info] = JSON.parse(execFileSync("npm", ["pack", id, "--json", "--pack-destination", packDir], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }));
      packed.set(id, info.integrity === meta.integrity ? path.join(packDir, info.filename) : null);
    } catch {
      packed.set(id, null);
    }
  }
  const tarball = packed.get(id);
  if (!tarball) return false;
  fs.mkdirSync(dest, { recursive: true });
  execFileSync("tar", ["-xzf", tarball, "--strip-components=1", "-C", dest]);
  return true;
}

const missing = [];
const fetched = [];
try {
for (const [key, meta] of entries) {
  const dest = path.join(staging, key.replace(/^node_modules/, ""));
  if (meta.link) {
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.symlinkSync(path.relative(path.dirname(dest), path.join(cwd, meta.resolved)), dest);
    continue;
  }
  const id = `${nameOf(key, meta)}@${meta.version}`;
  const from = installed.get(id);
  if (from) {
    clonePackage(from, dest);
  } else if (!meta.optional) {
    if (fetchFromRegistry(id, meta, dest)) fetched.push(id);
    else missing.push(id);
  }
}
for (const [key, meta] of entries) {
  if (!meta.link && fs.existsSync(path.join(staging, key.replace(/^node_modules/, "")))) linkBins(key, meta);
}
} catch (error) {
  fs.rmSync(staging, { recursive: true, force: true });
  throw error;
} finally {
  fs.rmSync(packDir, { recursive: true, force: true });
}

if (missing.length) {
  fs.rmSync(staging, { recursive: true, force: true });
  console.error(`relink aborted, not installed by bun: ${missing.join(" ")}`);
  process.exit(1);
}

fs.rmSync(retired, { recursive: true, force: true });
fs.renameSync(source, retired);
fs.renameSync(staging, source);
fs.rmSync(retired, { recursive: true, force: true });
console.log(`relinked ${entries.length} lockfile entries to npm layout`);
if (fetched.length) console.log(`fetched via npm pack (not installed by bun): ${[...new Set(fetched)].join(" ")}`);

const nodeBin = path.dirname(process.execPath);
const usesLavaMoat = Boolean(JSON.parse(fs.readFileSync(path.join(cwd, "package.json"), "utf8")).lavamoat?.allowScripts);
const [tool, args] = usesLavaMoat
  ? [path.join(nodeBin, "npx"), ["--no-install", "allow-scripts"]]
  : [path.join(nodeBin, "npm"), ["rebuild"]];
try {
  execFileSync(tool, args, { cwd, stdio: "inherit", env: { ...process.env, PATH: `${nodeBin}:${process.env.PATH}` } });
} catch {
  console.error(`dependency install scripts failed: ${path.basename(tool)} ${args.join(" ")}`);
  process.exit(usesLavaMoat ? 2 : 3);
}
