import fs from 'node:fs';
import path from 'node:path';
import { BridgeError } from './errors.ts';

export interface RootConfig {
  id: string;
  name: string;
  path: string;
  readOnly?: boolean;
}

export interface RootInfo {
  id: string;
  name: string;
  readOnly: boolean;
}

export interface FsEntry {
  name: string;
  type: 'file' | 'dir';
  size: number;
  modifiedAt: string;
}

export interface FsListResult {
  entries: FsEntry[];
  cursor: string | null;
}

export interface FsStat {
  name: string;
  type: 'file' | 'dir';
  size: number;
  modifiedAt: string;
}

export interface ResolvedPath {
  root: RootConfig;
  rootReal: string;
  absPath: string;
  relPath: string;
}

export interface ResolveOptions {
  allowEmpty: boolean;
}

function isControlOrBackslash(code: number): boolean {
  return code < 32 || code === 127 || code === 92;
}

/** Validates a client-relative POSIX path and returns it normalized. */
export function validateRelativePath(raw: unknown, allowEmpty: boolean): string {
  if (raw === undefined || raw === null) {
    if (allowEmpty) {
      return '';
    }
    throw new BridgeError(400, 'path_invalid', 'Path is required');
  }
  if (typeof raw !== 'string') {
    throw new BridgeError(400, 'path_invalid', 'Path must be a string');
  }
  let value: string = raw;
  if (value.length === 0) {
    if (allowEmpty) {
      return '';
    }
    throw new BridgeError(400, 'path_invalid', 'Path is required');
  }
  for (let i = 0; i < value.length; i++) {
    if (isControlOrBackslash(value.charCodeAt(i))) {
      throw new BridgeError(400, 'path_invalid', 'Path contains invalid characters');
    }
  }
  if (value.startsWith('/')) {
    throw new BridgeError(400, 'path_invalid', 'Path must be relative');
  }
  if (/^[A-Za-z]:/.test(value)) {
    throw new BridgeError(400, 'path_invalid', 'Absolute drive paths are not allowed');
  }
  if (value.endsWith('/')) {
    throw new BridgeError(400, 'path_invalid', 'Path must not end with a slash');
  }
  const segments: string[] = value.split('/');
  for (const segment of segments) {
    if (segment.length === 0 || segment === '.' || segment === '..') {
      throw new BridgeError(400, 'path_invalid', 'Path contains an invalid segment');
    }
  }
  return segments.join('/');
}

/** Validates an upload file name (single path segment, Windows-safe). */
export function validateFileName(raw: unknown): string {
  if (typeof raw !== 'string') {
    throw new BridgeError(400, 'invalid_argument', 'name is required');
  }
  const name: string = raw;
  if (name.length === 0 || name.length > 255) {
    throw new BridgeError(400, 'invalid_argument', 'name must be 1-255 characters');
  }
  if (name === '.' || name === '..' || name.endsWith('.') || name.endsWith(' ')) {
    throw new BridgeError(400, 'invalid_argument', 'name is invalid');
  }
  for (let i = 0; i < name.length; i++) {
    const code = name.charCodeAt(i);
    if (code < 32 || code === 127) {
      throw new BridgeError(400, 'invalid_argument', 'name contains control characters');
    }
  }
  if (/[\/\\:*?"<>|]/.test(name)) {
    throw new BridgeError(400, 'invalid_argument', 'name contains a path separator or reserved character');
  }
  return name;
}

export function isInternalPartName(name: string): boolean {
  return name.startsWith('.') && name.endsWith('.part');
}

function isInside(baseReal: string, candidate: string): boolean {
  const relative = path.relative(baseReal, candidate);
  return relative === '' || (!relative.startsWith('..' + path.sep) && relative !== '..' && !path.isAbsolute(relative));
}

/** Returns the first non-existing "name (n).ext" in dirAbs (or name itself if free). */
export function uniqueNameInDir(dirAbs: string, name: string): string {
  if (!fs.existsSync(path.join(dirAbs, name))) {
    return name;
  }
  const ext = path.extname(name);
  const base = ext.length > 0 ? name.substring(0, name.length - ext.length) : name;
  for (let index = 1; index <= 9999; index++) {
    const candidate = base + ' (' + index + ')' + ext;
    if (!fs.existsSync(path.join(dirAbs, candidate))) {
      return candidate;
    }
  }
  throw new BridgeError(409, 'conflict', 'Unable to choose a unique file name');
}

export class FileService {
  private readonly roots: RootConfig[];

  constructor(roots: RootConfig[]) {
    this.roots = roots.map((root: RootConfig): RootConfig => {
      return { id: root.id, name: root.name, path: path.resolve(root.path), readOnly: root.readOnly === true };
    });
  }

  getRootInfos(): RootInfo[] {
    return this.roots.map((root: RootConfig): RootInfo => {
      return { id: root.id, name: root.name, readOnly: root.readOnly === true };
    });
  }

  findRoot(rootId: unknown): RootConfig {
    if (typeof rootId !== 'string' || rootId.length === 0) {
      throw new BridgeError(400, 'invalid_argument', 'root is required');
    }
    const root = this.roots.find((item: RootConfig): boolean => item.id === rootId);
    if (root === undefined) {
      throw new BridgeError(403, 'root_not_allowed', 'Root is not allowed');
    }
    return root;
  }

  rootRealPath(root: RootConfig): string {
    try {
      return fs.realpathSync(root.path);
    } catch (error) {
      throw new BridgeError(404, 'path_not_found', 'Root directory is not available');
    }
  }

  /**
   * Resolves root + relative path, enforcing canonical containment. Throws
   * path_invalid / root_not_allowed / path_outside_root / path_not_found.
   */
  resolvePath(rootId: unknown, rawPath: unknown, options: ResolveOptions): ResolvedPath {
    const root = this.findRoot(rootId);
    const rootReal = this.rootRealPath(root);
    const relPath = validateRelativePath(rawPath, options.allowEmpty);
    const segments = relPath.length === 0 ? [] : relPath.split('/');
    const candidate = path.resolve(rootReal, ...segments);
    if (!isInside(rootReal, candidate)) {
      throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
    }
    if (fs.existsSync(candidate)) {
      let real: string;
      try {
        real = fs.realpathSync(candidate);
      } catch (error) {
        throw new BridgeError(403, 'path_outside_root', 'Path cannot be resolved inside the allowed root');
      }
      if (!isInside(rootReal, real)) {
        throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
      }
      return { root: root, rootReal: rootReal, absPath: real, relPath: relPath };
    }
    // Non-existing target: validate the nearest existing ancestor's real path.
    let ancestor = path.dirname(candidate);
    while (ancestor.length > 0 && !fs.existsSync(ancestor)) {
      const parent = path.dirname(ancestor);
      if (parent === ancestor) {
        break;
      }
      ancestor = parent;
    }
    if (fs.existsSync(ancestor)) {
      const ancestorReal = fs.realpathSync(ancestor);
      if (!isInside(rootReal, ancestorReal)) {
        throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
      }
      const candidateFromReal = path.resolve(ancestorReal, path.relative(ancestor, candidate));
      if (!isInside(rootReal, candidateFromReal)) {
        throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
      }
    }
    return { root: root, rootReal: rootReal, absPath: candidate, relPath: relPath };
  }

  /** Resolves a directory for upload; creates the default Downloads directory when missing. */
  resolveUploadDirectory(rootId: unknown, dirRaw: unknown, createIfMissing: boolean): ResolvedPath {
    const root = this.findRoot(rootId);
    if (typeof dirRaw !== 'string' || dirRaw.length === 0) {
      throw new BridgeError(400, 'path_invalid', 'dir must be a non-empty relative path');
    }
    const rootReal = this.rootRealPath(root);
    const relPath = validateRelativePath(dirRaw, false);
    const candidate = path.resolve(rootReal, ...relPath.split('/'));
    if (!isInside(rootReal, candidate)) {
      throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
    }
    if (!fs.existsSync(candidate)) {
      if (!createIfMissing) {
        throw new BridgeError(404, 'path_not_found', 'Target directory does not exist');
      }
      // Only create after validating the nearest existing ancestor.
      let ancestor = path.dirname(candidate);
      while (ancestor.length > 0 && !fs.existsSync(ancestor)) {
        const parent = path.dirname(ancestor);
        if (parent === ancestor) {
          break;
        }
        ancestor = parent;
      }
      if (fs.existsSync(ancestor)) {
        const ancestorReal = fs.realpathSync(ancestor);
        if (!isInside(rootReal, ancestorReal)) {
          throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
        }
      }
      fs.mkdirSync(candidate, { recursive: true });
    }
    let real: string;
    try {
      real = fs.realpathSync(candidate);
    } catch (error) {
      throw new BridgeError(404, 'path_not_found', 'Target directory is not available');
    }
    if (!isInside(rootReal, real)) {
      throw new BridgeError(403, 'path_outside_root', 'Path escapes the allowed root');
    }
    const stat = fs.statSync(real);
    if (!stat.isDirectory()) {
      throw new BridgeError(400, 'not_a_directory', 'Target path is not a directory');
    }
    if (root.readOnly === true) {
      throw new BridgeError(403, 'permission_denied', 'Root is read-only');
    }
    return { root: root, rootReal: rootReal, absPath: real, relPath: relPath };
  }

  list(rootId: unknown, rawPath: unknown, cursorRaw: unknown, limitRaw: unknown): FsListResult {
    const resolved = this.resolvePath(rootId, rawPath, { allowEmpty: true });
    if (!fs.existsSync(resolved.absPath)) {
      throw new BridgeError(404, 'path_not_found', 'Directory does not exist');
    }
    const stat = fs.statSync(resolved.absPath);
    if (!stat.isDirectory()) {
      throw new BridgeError(400, 'not_a_directory', 'Path is not a directory');
    }
    let limit = 200;
    if (limitRaw !== undefined && limitRaw !== null && String(limitRaw).length > 0) {
      const text = String(limitRaw);
      if (!/^[0-9]+$/.test(text)) {
        throw new BridgeError(400, 'invalid_argument', 'limit must be an integer in 1-500');
      }
      limit = Number(text);
      if (!Number.isInteger(limit) || limit < 1 || limit > 500) {
        throw new BridgeError(400, 'invalid_argument', 'limit must be an integer in 1-500');
      }
    }
    let offset = 0;
    if (cursorRaw !== undefined && cursorRaw !== null && String(cursorRaw).length > 0) {
      let decoded = '';
      try {
        decoded = Buffer.from(String(cursorRaw), 'base64url').toString('utf8');
      } catch (error) {
        decoded = '';
      }
      const match = /^offset:([0-9]+)$/.exec(decoded);
      if (match === null) {
        throw new BridgeError(400, 'invalid_argument', 'cursor is invalid');
      }
      offset = Number(match[1]);
    }
    const dirents = fs.readdirSync(resolved.absPath, { withFileTypes: true });
    const entries: FsEntry[] = [];
    for (const dirent of dirents) {
      const name = String(dirent.name);
      if (isInternalPartName(name)) {
        continue;
      }
      const full = path.join(resolved.absPath, name);
      let real: string;
      try {
        real = fs.realpathSync(full);
      } catch (error) {
        continue;
      }
      if (!isInside(resolved.rootReal, real)) {
        continue;
      }
      let itemStat: fs.Stats;
      try {
        itemStat = fs.statSync(full);
      } catch (error) {
        continue;
      }
      if (itemStat.isDirectory()) {
        entries.push({ name: name, type: 'dir', size: 0, modifiedAt: new Date(itemStat.mtimeMs).toISOString() });
      } else if (itemStat.isFile()) {
        entries.push({ name: name, type: 'file', size: itemStat.size, modifiedAt: new Date(itemStat.mtimeMs).toISOString() });
      }
    }
    entries.sort((a: FsEntry, b: FsEntry): number => {
      if (a.type !== b.type) {
        return a.type === 'dir' ? -1 : 1;
      }
      const left = a.name.toLowerCase();
      const right = b.name.toLowerCase();
      if (left < right) {
        return -1;
      }
      if (left > right) {
        return 1;
      }
      return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0);
    });
    const page = entries.slice(offset, offset + limit);
    const nextOffset = offset + page.length;
    const cursor = nextOffset < entries.length ? Buffer.from('offset:' + nextOffset, 'utf8').toString('base64url') : null;
    return { entries: page, cursor: cursor };
  }

  stat(rootId: unknown, rawPath: unknown): FsStat {
    const resolved = this.resolvePath(rootId, rawPath, { allowEmpty: false });
    if (!fs.existsSync(resolved.absPath)) {
      throw new BridgeError(404, 'file_not_found', 'File or directory does not exist');
    }
    const stat = fs.statSync(resolved.absPath);
    const name = path.basename(resolved.absPath);
    if (stat.isDirectory()) {
      return { name: name, type: 'dir', size: 0, modifiedAt: new Date(stat.mtimeMs).toISOString() };
    }
    return { name: name, type: 'file', size: stat.size, modifiedAt: new Date(stat.mtimeMs).toISOString() };
  }
}
