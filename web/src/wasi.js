// Runs one program for WASI preview 1 to its end, over files in memory.
const Bad = { File: 8, Argument: 28, Folder: 31, Seek: 70, Support: 58, Permission: 63, NoFolder: 54, NotFound: 44 };
const Type = { Unknown: 0, Terminal: 2, Folder: 3, File: 4, Link: 7 };
const AllRights = 0x1fffffffn, SeekAndTell = 0x24n;
const decoder = new TextDecoder(), encoder = new TextEncoder();

class Ended {
	constructor(code) { this.code = code; }
}

/**
 * @param module the compiled program: a WebAssembly.Module
 * @param options
 * `FS` has the files: a MemoryFiles, or Emscripten's FS with its MEMFS.
 * `args` begins with the program's name. The program finds `folder` in the variable PWD.
 * `read(bytes)` gives the number of bytes of the standard input that it has put there, 0 at the end.
 * `write(isError, bytes)` gets what the program writes.
 * `isTerminal` says whether the standard output and error are one.
 * @returns the exit code, 134 if the program broke off
 */
export function runWasi(module, { FS, args, environment = {}, folder, read = () => 0, write, isTerminal = false }) {
	let memory;
	const view = () => new DataView(memory.buffer), bytesAt = (at, length) => new Uint8Array(memory.buffer, at, length);
	const fail = errno => { throw new FS.ErrnoError(errno); };
	/** By their number: { end } for the standard ones, { path } for a folder, { stream } for a file. */
	const files = [{ end: 0 }, { end: 1 }, { end: 2 }, { path: '/' }];
	const Root = 3;
	const get = number => files[number] ?? fail(Bad.File);
	const streamOf = number => get(number).stream ?? fail(get(number).path === undefined ? Bad.Seek : Bad.Folder);
	const pathOf = (number, at, length) => `${get(number).path ?? fail(Bad.NoFolder)}/${decoder.decode(bytesAt(at, length))}`;
	const typeOf = mode => FS.isDir(mode) ? Type.Folder : FS.isLink(mode) ? Type.Link : FS.isFile(mode) ? Type.File : Type.Terminal;
	const typeOfEnd = end => end > 0 && isTerminal ? Type.Terminal : Type.Unknown;

	const put32 = (at, value) => view().setUint32(at, value, true);
	const put64 = (at, value) => view().setBigUint64(at, BigInt(value), true);
	const putStat = (at, stat) => {
		put64(at, stat.dev);
		put64(at + 8, stat.ino);
		put64(at + 16, typeOf(stat.mode));
		put64(at + 24, stat.nlink);
		put64(at + 32, stat.size);
		[stat.atime, stat.mtime, stat.ctime].forEach((time, i) => put64(at + 40 + 8 * i, BigInt(+time) * 1000000n));
	};
	const setTimes = (path, accessed, changed, flags) => {
		const stat = FS.stat(path), now = Date.now();
		const choose = (time, isGiven, isNow, old) => isNow ? now : isGiven ? Number(time / 1000000n) : +old;
		FS.utime(path, choose(accessed, flags & 1, flags & 2, stat.atime), choose(changed, flags & 4, flags & 8, stat.mtime));
	};
	const partsAt = (at, count) => Array.from({ length: count }, (_, i) => bytesAt(view().getUint32(at + 8 * i, true), view().getUint32(at + 8 * i + 4, true)));

	const variables = Object.entries({ ...environment, PWD: folder }).map(([name, value]) => `${name}=${value}`);
	const putSizes = (list, count, size) => {
		put32(count, list.length);
		put32(size, list.reduce((sum, text) => sum + encoder.encode(text).length + 1, 0));
	};
	const putTexts = (list, pointers, buffer) => {
		for (const text of list) {
			const bytes = encoder.encode(text + '\0');
			put32(pointers, buffer);
			bytesAt(buffer, bytes.length).set(bytes);
			pointers += 4;
			buffer += bytes.length;
		}
	};
	const timeOf = clock => BigInt(Math.round((clock === 0 ? Date.now() : performance.now()) * 1000)) * 1000n;

	/** Reads into the parts until one is not filled. */
	const readParts = (parts, readPart) => {
		let sum = 0;
		for (const part of parts) {
			if (part.length === 0)
				continue;
			const count = readPart(part, sum);
			sum += count;
			if (count < part.length)
				break;
		}
		return sum;
	};
	const writeParts = (parts, writePart) => {
		let sum = 0;
		for (const part of parts) {
			if (part.length > 0)
				writePart(part, sum);
			sum += part.length;
		}
		return sum;
	};

	const calls = {
		args_sizes_get: (count, size) => putSizes(args, count, size),
		args_get: (pointers, buffer) => putTexts(args, pointers, buffer),
		environ_sizes_get: (count, size) => putSizes(variables, count, size),
		environ_get: (pointers, buffer) => putTexts(variables, pointers, buffer),
		clock_res_get: (_, at) => put64(at, 1000),
		clock_time_get: (clock, _, at) => put64(at, timeOf(clock)),
		random_get(at, length) {
			for (let done = 0; done < length; done += 65536) // It gives no more at a time.
				crypto.getRandomValues(bytesAt(at + done, Math.min(65536, length - done)));
		},
		sched_yield() { },
		proc_exit(code) { throw new Ended(code); },
		/** Waits for the first time that comes. The standard input is always ready. */
		poll_oneoff(subscriptions, events, count, done) {
			const waits = Array.from({ length: count }, (_, i) => {
				const at = subscriptions + 48 * i;
				if (view().getUint8(at + 8) !== 0)
					return 0;
				const time = view().getBigUint64(at + 24, true), isAbsolute = view().getUint16(at + 40, true) & 1;
				return Math.max(0, Number(isAbsolute ? time - timeOf(view().getUint32(at + 16, true)) : time) / 1e6);
			});
			const wait = Math.min(...waits);
			if (wait > 0)
				Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, wait);
			let at = events;
			waits.forEach((own, i) => {
				if (own > wait)
					return;
				bytesAt(at, 32).fill(0);
				put64(at, view().getBigUint64(subscriptions + 48 * i, true));
				view().setUint8(at + 10, view().getUint8(subscriptions + 48 * i + 8));
				at += 32;
			});
			put32(done, (at - events) / 32);
		},

		fd_prestat_get(number, at) {
			if (number !== Root)
				fail(Bad.File);
			put32(at, 0);
			put32(at + 4, 1);
		},
		fd_prestat_dir_name: (_, at) => view().setUint8(at, 47 /* / */),
		fd_fdstat_get(number, at) {
			const file = get(number);
			const type = file.stream ? typeOf(file.stream.node.mode) : file.path !== undefined ? Type.Folder : typeOfEnd(file.end);
			bytesAt(at, 24).fill(0);
			view().setUint8(at, type);
			view().setUint16(at + 2, file.appends ? 1 : 0, true);
			put64(at + 8, type === Type.Terminal ? AllRights & ~SeekAndTell : AllRights);
			put64(at + 16, AllRights);
		},
		fd_fdstat_set_flags() { },
		fd_filestat_get(number, at) {
			const file = get(number);
			if (file.end !== undefined) {
				bytesAt(at, 64).fill(0);
				view().setUint8(at + 16, typeOfEnd(file.end));
			} else {
				putStat(at, FS.stat(file.stream ? FS.getPath(file.stream.node) : file.path));
			}
		},
		fd_filestat_set_size: (number, size) => FS.ftruncate(streamOf(number).fd, Number(size)),
		fd_filestat_set_times: (number, accessed, changed, flags) => setTimes(FS.getPath(streamOf(number).node), accessed, changed, flags),
		fd_advise() { },
		fd_sync() { },
		fd_datasync() { },
		fd_close(number) {
			const { stream } = get(number);
			if (stream)
				FS.close(stream);
			delete files[number];
		},
		fd_renumber(from, to) {
			files[to] = get(from);
			delete files[from];
		},
		fd_read(number, at, count, done) {
			const file = get(number);
			if (file.path !== undefined)
				fail(Bad.Folder);
			if (file.end > 0)
				fail(Bad.File);
			put32(done, readParts(partsAt(at, count), part => file.stream ? FS.read(file.stream, part, 0, part.length) : read(part)));
		},
		fd_pread: (number, at, count, offset, done) =>
			put32(done, readParts(partsAt(at, count), (part, before) => FS.read(streamOf(number), part, 0, part.length, Number(offset) + before))),
		fd_write(number, at, count, done) {
			const file = get(number);
			if (file.path !== undefined || file.end === 0)
				fail(Bad.File);
			put32(done, writeParts(partsAt(at, count), part => file.stream ? FS.write(file.stream, part, 0, part.length) : write(file.end === 2, part.slice())));
		},
		fd_pwrite: (number, at, count, offset, done) =>
			put32(done, writeParts(partsAt(at, count), (part, before) => FS.write(streamOf(number), part, 0, part.length, Number(offset) + before))),
		fd_seek: (number, offset, from, at) => put64(at, FS.llseek(streamOf(number), Number(offset), from)),
		fd_tell: (number, at) => put64(at, streamOf(number).position),
		fd_readdir(number, buffer, length, start, done) {
			const file = get(number);
			const path = file.path ?? fail(Bad.NoFolder);
			if (start === 0n || !file.names)
				file.names = FS.readdir(path);
			let used = 0;
			for (let i = Number(start); i < file.names.length && used < length; i++) {
				let node;
				try {
					({ node } = FS.lookupPath(`${path}/${file.names[i]}`));
				} catch {
					continue; // Deleted meanwhile.
				}
				const name = encoder.encode(file.names[i]), entry = new Uint8Array(24 + name.length), data = new DataView(entry.buffer);
				data.setBigUint64(0, BigInt(i + 1), true);
				data.setBigUint64(8, BigInt(node.id), true);
				data.setUint32(16, name.length, true);
				data.setUint8(20, typeOf(node.mode));
				entry.set(name, 24);
				const part = entry.subarray(0, length - used); // The program asks again for one that is cut off.
				bytesAt(buffer + used, part.length).set(part);
				used += part.length;
			}
			put32(done, used);
		},

		path_open(folderNumber, follows, at, length, flags, rights, _, fileFlags, opened) {
			const path = pathOf(folderNumber, at, length), canRead = (rights & 2n) !== 0n, canWrite = (rights & 64n) !== 0n;
			const mayMake = flags & 1, wantsFolder = flags & 2, appends = fileFlags & 1;
			let node = null;
			try {
				({ node } = FS.lookupPath(path, { follow: !!(follows & 1) }));
			} catch (e) {
				if (!mayMake || e.errno !== Bad.NotFound)
					throw e;
			}
			let file;
			if (node && FS.isDir(node.mode)) {
				if (canWrite && !wantsFolder)
					fail(Bad.Folder);
				file = { path: FS.getPath(node) };
			} else {
				if (wantsFolder)
					fail(node ? Bad.NoFolder : Bad.NotFound);
				// O_CREAT, O_EXCL, O_TRUNC and O_APPEND
				const mode = (canWrite ? canRead ? 2 : 1 : 0) | (mayMake ? 0o100 : 0) | (flags & 4 ? 0o200 : 0) | (flags & 8 ? 0o1000 : 0) | (appends ? 0o2000 : 0);
				file = { stream: FS.open(path, mode, 0o666), appends };
			}
			let number = Root + 1;
			while (files[number])
				number++;
			files[number] = file;
			put32(opened, number);
		},
		path_filestat_get(number, follows, at, length, stat) {
			const path = pathOf(number, at, length);
			putStat(stat, follows & 1 ? FS.stat(path) : FS.lstat(path));
		},
		path_filestat_set_times: (number, _, at, length, accessed, changed, flags) => setTimes(pathOf(number, at, length), accessed, changed, flags),
		path_create_directory: (number, at, length) => FS.mkdir(pathOf(number, at, length)),
		path_remove_directory: (number, at, length) => FS.rmdir(pathOf(number, at, length)),
		path_unlink_file: (number, at, length) => FS.unlink(pathOf(number, at, length)),
		path_rename: (number, at, length, toNumber, to, toLength) => FS.rename(pathOf(number, at, length), pathOf(toNumber, to, toLength)),
		path_readlink(number, at, length, buffer, size, done) {
			const link = encoder.encode(FS.readlink(pathOf(number, at, length))).subarray(0, size);
			bytesAt(buffer, link.length).set(link);
			put32(done, link.length);
		},
		path_symlink: () => fail(Bad.Permission),
		path_link: () => fail(Bad.Permission),
	};

	const imports = {};
	for (const { name } of WebAssembly.Module.imports(module)) {
		const call = calls[name];
		imports[name] = !call ? () => Bad.Support : (...values) => {
			try {
				call(...values);
				return 0;
			} catch (e) {
				if (e instanceof FS.ErrnoError)
					return e.errno; // Emscripten has WASI's numbers.
				throw e;
			}
		};
	}
	const instance = new WebAssembly.Instance(module, { wasi_snapshot_preview1: imports });
	({ memory } = instance.exports);
	try {
		instance.exports._start();
		return 0;
	} catch (e) {
		if (e instanceof Ended)
			return e.code;
		if (!(e instanceof WebAssembly.RuntimeError) && !(e instanceof RangeError))
			throw e;
		write(true, encoder.encode(`${args[0]}: ${e.message}\n`));
		return 134;
	} finally {
		for (const file of files) {
			if (file?.stream)
				FS.close(file.stream);
		}
	}
}
