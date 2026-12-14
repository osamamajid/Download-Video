// The user's files on the server: where they live, and what the app knows
// about them beyond the file itself (folder, pinned, duration).
//
// Files stay in downloads/videos, downloads/audios and downloads/files.
// Folders are labels kept in downloads/.library.json, so moving a file to a
// folder never moves it on disk and its link keeps working.

const fs = require('fs-extra');
const path = require('path');

const DOWNLOADS_DIR = process.env.DOWNLOADS_DIR
  ? path.resolve(process.env.DOWNLOADS_DIR)
  : path.join(__dirname, '..', 'downloads');

const TYPES = {
  video: { dir: path.join(DOWNLOADS_DIR, 'videos'), publicDir: 'videos' },
  audio: { dir: path.join(DOWNLOADS_DIR, 'audios'), publicDir: 'audios' },
  // Images, PDFs and other files downloaded from a direct link, and the
  // pictures and stickers the tools make.
  file: { dir: path.join(DOWNLOADS_DIR, 'files'), publicDir: 'files' },
};

const META_PATH = path.join(DOWNLOADS_DIR, '.library.json');
const THUMBS_DIR = path.join(DOWNLOADS_DIR, '.thumbs');

function ensureDirs() {
  fs.ensureDirSync(DOWNLOADS_DIR);
  for (const t of Object.values(TYPES)) fs.ensureDirSync(t.dir);
  fs.ensureDirSync(THUMBS_DIR);
}
ensureDirs();

// ---------------------------------------------------------------------------
// Metadata
// ---------------------------------------------------------------------------

let meta = null;

function loadMeta() {
  if (meta) return meta;
  try {
    meta = fs.readJsonSync(META_PATH);
  } catch {
    meta = {};
  }
  meta.files = meta.files && typeof meta.files === 'object' ? meta.files : {};
  meta.folders = Array.isArray(meta.folders) ? meta.folders : [];
  return meta;
}

function saveMeta() {
  const tmp = `${META_PATH}.tmp`;
  fs.writeJsonSync(tmp, loadMeta(), { spaces: 1 });
  fs.moveSync(tmp, META_PATH, { overwrite: true });
}

const key = (type, name) => `${type}/${name}`;

function fileMeta(type, name) {
  return loadMeta().files[key(type, name)] || {};
}

function setFileMeta(type, name, fields) {
  const m = loadMeta();
  const k = key(type, name);
  const next = { ...(m.files[k] || {}), ...fields };
  for (const [f, v] of Object.entries(next)) {
    if (v === null || v === undefined || v === false || v === '') delete next[f];
  }
  if (Object.keys(next).length) m.files[k] = next;
  else delete m.files[k];
  saveMeta();
}

function moveFileMeta(type, from, to) {
  const m = loadMeta();
  const old = m.files[key(type, from)];
  delete m.files[key(type, from)];
  if (old) m.files[key(type, to)] = old;
  saveMeta();
}

// ---------------------------------------------------------------------------
// Names
// ---------------------------------------------------------------------------

// Files that are still being written, or intermediate pieces yt-dlp merges.
function isPartialFile(name) {
  return (
    name.endsWith('.part') ||
    name.endsWith('.ytdl') ||
    name.endsWith('.temp') ||
    name.endsWith('.tmp') ||
    name.includes('.part-Frag') ||
    name.startsWith('temp_') ||
    /\.f[0-9a-z_-]+\.[a-z0-9]+$/i.test(name)
  );
}

// A plain file name inside a library folder, never a path.
function isSafeName(name) {
  return (
    typeof name === 'string' &&
    name.length > 0 &&
    name.length <= 255 &&
    name === path.basename(name) &&
    !name.startsWith('.') &&
    !/[\\/\0]/.test(name)
  );
}

function typeInfo(type) {
  return Object.prototype.hasOwnProperty.call(TYPES, type) ? TYPES[type] : null;
}

// Full path of a library file, or null if the type or name is not allowed.
function resolveFile(type, name) {
  const t = typeInfo(type);
  if (!t || !isSafeName(name)) return null;
  return path.join(t.dir, name);
}

// Cleans a name the user typed: no folders, no control characters, no
// leading dots, at most 120 characters.
function cleanBaseName(input) {
  if (typeof input !== 'string') return '';
  return input
    .replace(/[\\/:*?"<>|\0-\x1f]/g, ' ')
    .replace(/\s+/g, ' ')
    .replace(/^[.\s]+/, '')
    .trim()
    .slice(0, 120)
    .trim();
}

// "name.mp4" -> "name (2).mp4" when the name is taken.
function uniqueName(dir, wanted) {
  const ext = path.extname(wanted);
  const base = wanted.slice(0, wanted.length - ext.length);
  let candidate = wanted;
  for (let i = 2; fs.existsSync(path.join(dir, candidate)); i++) {
    candidate = `${base} (${i})${ext}`;
  }
  return candidate;
}

// Job tags ("-1a2b3c4d") are part of every downloaded file name so the server
// can find the file again; the app shows the name without them.
function displayName(name) {
  const ext = path.extname(name);
  return name.slice(0, name.length - ext.length).replace(/-[0-9a-f]{8}$/i, '');
}

function publicPath(type, name) {
  return `/downloads/${TYPES[type].publicDir}/${encodeURIComponent(name)}`;
}

// ---------------------------------------------------------------------------
// Listing
// ---------------------------------------------------------------------------

const IMAGE_EXT = /\.(jpe?g|png|gif|webp|bmp|heic)$/i;

function fileKind(type, name) {
  if (type !== 'file') return type;
  if (IMAGE_EXT.test(name)) return 'image';
  if (/\.pdf$/i.test(name)) return 'pdf';
  return 'document';
}

function describe(type, name) {
  const full = resolveFile(type, name);
  const stats = fs.statSync(full);
  const m = fileMeta(type, name);
  return {
    name,
    title: m.title || displayName(name),
    type,
    kind: fileKind(type, name),
    ext: path.extname(name).slice(1).toLowerCase(),
    size: stats.size,
    date: stats.mtime,
    path: publicPath(type, name),
    folder: m.folder || null,
    pinned: Boolean(m.pinned),
    duration: m.duration || null,
    source: m.source || null,
  };
}

function listFiles() {
  const out = [];
  for (const type of Object.keys(TYPES)) {
    for (const name of fs.readdirSync(TYPES[type].dir)) {
      if (isPartialFile(name) || !isSafeName(name)) continue;
      try {
        if (!fs.statSync(path.join(TYPES[type].dir, name)).isFile()) continue;
        out.push(describe(type, name));
      } catch {
        // removed while listing
      }
    }
  }
  return out.sort((a, b) => b.date - a.date);
}

function listFolders(files = listFiles()) {
  const counts = new Map();
  for (const f of files) {
    if (f.folder) counts.set(f.folder, (counts.get(f.folder) || 0) + 1);
  }
  const names = [...new Set([...loadMeta().folders, ...counts.keys()])];
  return names.map(name => ({ name, count: counts.get(name) || 0 }));
}

// ---------------------------------------------------------------------------
// Changes
// ---------------------------------------------------------------------------

class LibraryError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function requireFile(type, name) {
  const full = resolveFile(type, name);
  if (!full) throw new LibraryError(400, 'اسم الملف غير صحيح');
  if (!fs.existsSync(full)) throw new LibraryError(404, 'الملف غير موجود');
  return full;
}

function cleanFolderName(name) {
  const clean = cleanBaseName(name).slice(0, 60).trim();
  if (!clean) throw new LibraryError(400, 'اكتب اسمًا للمجلد');
  return clean;
}

function createFolder(name) {
  const clean = cleanFolderName(name);
  const m = loadMeta();
  if (!m.folders.includes(clean)) m.folders.push(clean);
  saveMeta();
  return clean;
}

function renameFolder(from, to) {
  const clean = cleanFolderName(to);
  const m = loadMeta();
  const exists = m.folders.includes(from) || Object.values(m.files).some(f => f.folder === from);
  if (!exists) throw new LibraryError(404, 'المجلد غير موجود');
  m.folders = [...new Set([...m.folders.filter(f => f !== from), clean])];
  for (const f of Object.values(m.files)) if (f.folder === from) f.folder = clean;
  saveMeta();
  return clean;
}

// Deleting a folder keeps its files; they go back to "no folder".
function deleteFolder(name) {
  const m = loadMeta();
  m.folders = m.folders.filter(f => f !== name);
  for (const [k, f] of Object.entries(m.files)) {
    if (f.folder === name) {
      delete f.folder;
      if (!Object.keys(f).length) delete m.files[k];
    }
  }
  saveMeta();
}

function updateFile(type, name, changes) {
  const full = requireFile(type, name);
  let current = name;

  if (changes.title !== undefined) {
    const base = cleanBaseName(changes.title);
    if (!base) throw new LibraryError(400, 'اكتب اسمًا للملف');
    const wanted = `${base}${path.extname(name)}`;
    if (wanted !== name) {
      const dir = path.dirname(full);
      if (fs.existsSync(path.join(dir, wanted))) throw new LibraryError(409, 'يوجد ملف بهذا الاسم');
      fs.renameSync(full, path.join(dir, wanted));
      moveFileMeta(type, name, wanted);
      moveThumb(type, name, wanted);
      current = wanted;
    }
    setFileMeta(type, current, { title: null });
  }
  if (changes.folder !== undefined) {
    const folder = changes.folder ? cleanFolderName(changes.folder) : null;
    if (folder) createFolder(folder);
    setFileMeta(type, current, { folder });
  }
  if (changes.pinned !== undefined) {
    setFileMeta(type, current, { pinned: Boolean(changes.pinned) });
  }
  return describe(type, current);
}

function copyFile(type, name) {
  const full = requireFile(type, name);
  const ext = path.extname(name);
  const target = uniqueName(path.dirname(full), `${displayName(name)} - نسخة${ext}`);
  fs.copySync(full, path.join(path.dirname(full), target));
  const m = fileMeta(type, name);
  setFileMeta(type, target, { folder: m.folder, duration: m.duration, source: m.source });
  return describe(type, target);
}

function deleteFile(type, name) {
  const full = requireFile(type, name);
  fs.removeSync(full);
  setFileMeta(type, name, { folder: null, pinned: null, duration: null, source: null, title: null });
  fs.removeSync(thumbPath(type, name));
}

// ---------------------------------------------------------------------------
// Thumbnails
// ---------------------------------------------------------------------------

function thumbPath(type, name) {
  return path.join(THUMBS_DIR, type, `${name}.jpg`);
}

function moveThumb(type, from, to) {
  const a = thumbPath(type, from);
  if (fs.existsSync(a)) fs.moveSync(a, thumbPath(type, to), { overwrite: true });
}

module.exports = {
  DOWNLOADS_DIR,
  TYPES,
  THUMBS_DIR,
  LibraryError,
  isPartialFile,
  isSafeName,
  typeInfo,
  resolveFile,
  requireFile,
  cleanBaseName,
  uniqueName,
  displayName,
  publicPath,
  fileMeta,
  setFileMeta,
  describe,
  listFiles,
  listFolders,
  createFolder,
  renameFolder,
  deleteFolder,
  updateFile,
  copyFile,
  deleteFile,
  thumbPath,
  _resetForTests() {
    meta = null;
    ensureDirs();
  },
};
