// Files and folders in memory, with the part of Emscripten's FS that wasi.js and changes.js use. There are no links and no rights.
const Folder = 0o040000, File = 0o100000, Kind = 0o170000;
const Errno = { Exists: 20, Argument: 28, IsFolder: 31, NotFound: 44, NoFolder: 54, NotEmpty: 55, BadFile: 8 };
const encoder = new TextEncoder(), decoder = new TextDecoder();

class ErrnoError extends Error {
	constructor(errno) {
		super(`WASI error ${errno}`);
		this.errno = errno;
	}
}
const fail = errno => { throw new ErrnoError(errno); };

export class MemoryFiles {
	ErrnoError = ErrnoError;
	#lastId = 0;
	#streams = new Map();
	#root = this.#makeNode('', null, Folder | 0o777);

	#makeNode(name, parent, mode) {
		// A folder's contents have no names from Object.prototype.
		const node = { id: ++this.#lastId, name, parent: null, mode, contents: null, usedBytes: 0, version: 0, mtime: Date.now(), atime: Date.now(), ctime: Date.now() };
		node.contents = this.isDir(mode) ? Object.create(null) : new Uint8Array();
		node.parent = parent ?? node;
		if (parent) {
			parent.contents[name] = node;
			this.#touch(parent);
		}
		return node;
	}

	#touch(node) {
		node.mtime = node.ctime = Date.now();
		node.version++; // Two changes may come within a millisecond.
	}

	isDir(mode) { return (mode & Kind) === Folder; }
	isFile(mode) { return (mode & Kind) === File; }
	isLink() { return false; }

	/** Gives the folder and the name in it; the name is '' for the root. */
	#split(path) {
		const names = [];
		for (const name of path.split('/')) {
			if (name === '..')
				names.pop();
			else if (name !== '' && name !== '.')
				names.push(name);
		}
		const last = names.pop() ?? '';
		let folder = this.#root;
		for (const name of names) {
			folder = folder.contents[name] ?? fail(Errno.NotFound);
			if (!this.isDir(folder.mode))
				fail(Errno.NoFolder);
		}
		return [folder, last];
	}

	#find(path) {
		const [folder, name] = this.#split(path);
		const node = name === '' ? folder : folder.contents[name];
		if (node && !this.isDir(node.mode) && path.endsWith('/'))
			fail(Errno.NoFolder);
		return node;
	}

	lookupPath(path) { return { node: this.#find(path) ?? fail(Errno.NotFound) }; }

	getPath(node) {
		const names = [];
		for (; node.parent !== node; node = node.parent)
			names.unshift(node.name);
		return '/' + names.join('/');
	}

	stat(path) {
		const { node } = this.lookupPath(path);
		return { dev: 1, ino: node.id, mode: node.mode, nlink: 1, size: node.usedBytes, atime: node.atime, mtime: node.mtime, ctime: node.ctime };
	}
	lstat(path) { return this.stat(path); }
	utime(path, accessed, changed) {
		const { node } = this.lookupPath(path);
		node.atime = +accessed;
		node.mtime = +changed;
	}
	readlink(path) {
		this.lookupPath(path);
		fail(Errno.Argument);
	}

	readdir(path) {
		const { node } = this.lookupPath(path);
		return this.isDir(node.mode) ? ['.', '..', ...Object.keys(node.contents)] : fail(Errno.NoFolder);
	}
	mkdir(path) {
		const [folder, name] = this.#split(path);
		if (name === '' || folder.contents[name])
			fail(Errno.Exists);
		this.#makeNode(name, folder, Folder | 0o777);
	}
	mkdirTree(path) {
		let at = '';
		for (const name of path.split('/').filter(name => name)) {
			at += '/' + name;
			const node = this.#find(at);
			if (!node)
				this.mkdir(at);
			else if (!this.isDir(node.mode))
				fail(Errno.NoFolder);
		}
	}

	#remove(path, isFolder) {
		const [folder, name] = this.#split(path);
		const node = name === '' ? fail(Errno.Argument) : folder.contents[name] ?? fail(Errno.NotFound);
		if (this.isDir(node.mode) !== isFolder)
			fail(isFolder ? Errno.NoFolder : Errno.IsFolder);
		if (isFolder && Object.keys(node.contents).length > 0)
			fail(Errno.NotEmpty);
		delete folder.contents[name];
		this.#touch(folder);
	}
	rmdir(path) { this.#remove(path, true); }
	unlink(path) { this.#remove(path, false); }

	rename(from, to) {
		const [oldFolder, oldName] = this.#split(from), [folder, name] = this.#split(to);
		if (oldName === '' || name === '')
			fail(Errno.Argument);
		const node = oldFolder.contents[oldName] ?? fail(Errno.NotFound), there = folder.contents[name];
		if (there === node)
			return;
		for (let at = folder; at !== at.parent; at = at.parent) {
			if (at === node)
				fail(Errno.Argument); // Into itself.
		}
		if (there)
			this.#remove(to, this.isDir(node.mode));
		delete oldFolder.contents[oldName];
		folder.contents[name] = node;
		node.name = name;
		node.parent = folder;
		this.#touch(oldFolder);
		this.#touch(folder);
	}

	/** @param flags those of Linux */
	open(path, flags) {
		const [folder, name] = this.#split(path);
		let node = this.#find(path);
		if (!node) {
			if (!(flags & 0o100) || path.endsWith('/'))
				fail(Errno.NotFound);
			node = this.#makeNode(name, folder, File | 0o777);
		} else if ((flags & 0o300) === 0o300) {
			fail(Errno.Exists);
		}
		if (this.isDir(node.mode))
			fail(Errno.IsFolder);
		if (flags & 0o1000)
			this.#resize(node, 0);
		const stream = { fd: this.#lastId++, node, position: 0, flags };
		this.#streams.set(stream.fd, stream);
		return stream;
	}
	close(stream) { this.#streams.delete(stream.fd); }

	#resize(node, size) {
		if (size > node.contents.length) {
			const larger = new Uint8Array(Math.max(size, Math.min(node.contents.length * 2, node.contents.length + (1 << 26))));
			larger.set(node.contents.subarray(0, node.usedBytes));
			node.contents = larger;
		} else {
			node.contents.fill(0, size, node.usedBytes); // It may grow again.
		}
		node.usedBytes = size;
		this.#touch(node);
	}
	ftruncate(number, size) {
		const { node, flags } = this.#streams.get(number) ?? fail(Errno.BadFile);
		if ((flags & 3) === 0)
			fail(Errno.Argument);
		this.#resize(node, size);
	}

	/** Without a place it reads or writes at the stream's position and moves it. */
	read(stream, buffer, offset, length, place) {
		const { node } = stream, at = place ?? stream.position, part = node.contents.subarray(at, Math.max(at, Math.min(at + length, node.usedBytes)));
		if ((stream.flags & 3) === 1)
			fail(Errno.BadFile);
		buffer.set(part, offset);
		if (place === undefined)
			stream.position += part.length;
		return part.length;
	}
	write(stream, buffer, offset, length, place) {
		const { node } = stream;
		if ((stream.flags & 3) === 0)
			fail(Errno.BadFile);
		const at = place ?? (stream.flags & 0o2000 ? node.usedBytes : stream.position);
		if (at + length > node.usedBytes)
			this.#resize(node, at + length);
		node.contents.set(buffer.subarray(offset, offset + length), at);
		this.#touch(node);
		if (place === undefined)
			stream.position = at + length;
		return length;
	}
	llseek(stream, offset, from) {
		const place = offset + (from === 1 ? stream.position : from === 2 ? stream.node.usedBytes : 0);
		return stream.position = place < 0 ? fail(Errno.Argument) : place;
	}

	readFile(path, { encoding } = {}) {
		const { node } = this.lookupPath(path);
		if (this.isDir(node.mode))
			fail(Errno.IsFolder);
		const bytes = node.contents.slice(0, node.usedBytes);
		return encoding ? decoder.decode(bytes) : bytes;
	}
	/** @param canOwn the bytes are not copied: the caller leaves them alone */
	writeFile(path, content, { canOwn = false } = {}) {
		const stream = this.open(path, 0o1101), bytes = typeof content === 'string' ? encoder.encode(content) : content;
		stream.node.contents = canOwn ? bytes : bytes.slice();
		stream.node.usedBytes = bytes.length;
		this.close(stream);
	}
}
