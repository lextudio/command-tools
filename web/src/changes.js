// Two file systems that have the same files: what has changed on one side goes to the other. `known` (path -> stamp) is what the other side has.
// A change is [path, bytes, time] for a file, [path, true] for a folder and [path, null] for what is gone.
const FolderStamp = 'folder';
/** Others have no version: there, two changes of one millisecond that leave the size are one. */
const stampOf = node => `${+(node.mtime ?? node.timestamp)} ${node.usedBytes} ${node.version ?? ''}`;

function* walk(FS, folder, path) {
	for (const name of Object.keys(folder.contents)) {
		const node = folder.contents[name], full = `${path}/${name}`;
		if (FS.isDir(node.mode)) {
			yield [full, node, true];
			yield* walk(FS, node, full);
		} else if (FS.isFile(node.mode)) {
			yield [full, node, false];
		}
	}
}

/** Gives what changed since, and brings `known` up to date. */
export function takeChanges(FS, known, isWanted = () => true) {
	const changes = [], seen = new Set();
	for (const [path, node, isFolder] of walk(FS, FS.lookupPath('/').node, '')) {
		if (!isWanted(path))
			continue;
		seen.add(path);
		const stamp = isFolder ? FolderStamp : stampOf(node);
		if (known.get(path) === stamp)
			continue;
		known.set(path, stamp);
		changes.push(isFolder ? [path, true] : [path, FS.readFile(path), +(node.mtime ?? node.timestamp)]);
	}
	// First what is gone, a folder after its files: something else may have the name now.
	const gone = [...known.keys()].filter(path => !seen.has(path)).sort().reverse();
	for (const path of gone)
		known.delete(path);
	return [...gone.map(path => [path, null]), ...changes];
}

export function applyChanges(FS, known, changes) {
	const find = path => {
		try {
			return FS.lookupPath(path).node;
		} catch {
			return null;
		}
	};
	for (const [path, content, time] of changes) {
		const node = find(path), wantsFolder = content === true;
		if (node && (content === null || FS.isDir(node.mode) !== wantsFolder)) {
			if (!FS.isDir(node.mode))
				FS.unlink(path);
			else if (Object.keys(node.contents).length === 0)
				FS.rmdir(path);
			else if (content === null) // The other side does not know of what is in it.
				continue;
		}
		if (content === null) {
			known.delete(path);
			continue;
		}
		FS.mkdirTree(wantsFolder ? path : path.slice(0, path.lastIndexOf('/')) || '/');
		if (!wantsFolder) {
			FS.writeFile(path, content, { canOwn: true });
			FS.utime(path, time, time);
		}
		known.set(path, wantsFolder ? FolderStamp : stampOf(find(path)));
	}
}

/** For postMessage: the bytes move to the other side. */
export const buffersOf = changes => changes.filter(([, content]) => content instanceof Uint8Array).map(([, bytes]) => bytes.buffer);
