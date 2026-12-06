import { fileUri, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import fs from '@ohos.file.fs';

const COPY_BUFFER_SIZE = 4 * 1024 * 1024;

export class PickedFile {
  uri: string = '';
  name: string = '';
}

export class OutputFolder {
  uri: string = '';
  path: string = '';
}

export interface CopyProgress {
  copied: number;
  total: number;
}

export type CopyProgressCallback = (progress: CopyProgress) => void;
export type CancelCheck = () => boolean;

export class FileService {
  static async pickInput(context: common.UIAbilityContext): Promise<PickedFile | undefined> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris === undefined || uris.length === 0) {
      return undefined;
    }
    const picked = new PickedFile();
    picked.uri = uris[0];
    picked.name = FileService.safeNameFromUri(uris[0]);
    return picked;
  }

  static async pickInputs(context: common.UIAbilityContext, maxCount: number = 200): Promise<PickedFile[]> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = maxCount;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris === undefined || uris.length === 0) {
      return [];
    }
    const result: PickedFile[] = [];
    for (const uri of uris) {
      const picked = new PickedFile();
      picked.uri = uri;
      picked.name = FileService.safeNameFromUri(uri);
      result.push(picked);
    }
    return result;
  }

  static async pickFolder(context: common.UIAbilityContext): Promise<string | undefined> {
    const options = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris === undefined || uris.length === 0) {
      return undefined;
    }
    return uris[0];
  }

  static async listFolderMedia(folderUri: string): Promise<PickedFile[]> {
    const names = fs.listFileSync(folderUri, { recursion: true });
    const result: PickedFile[] = [];
    const root = folderUri.endsWith('/') ? folderUri.substring(0, folderUri.length - 1) : folderUri;
    for (const name of names) {
      if (!FileService.isMediaFile(name)) {
        continue;
      }
      const relative = name.startsWith('/') ? name.substring(1) : name;
      const picked = new PickedFile();
      picked.uri = `${root}/${relative}`;
      picked.name = FileService.safeNameFromUri(relative);
      result.push(picked);
      if (result.length >= 500) {
        break;
      }
    }
    return result;
  }

  private static isMediaFile(name: string): boolean {
    const lower = name.toLowerCase();
    const dot = lower.lastIndexOf('.');
    if (dot < 0) {
      return false;
    }
    const ext = lower.substring(dot);
    return ['.mp4', '.mkv', '.mov', '.avi', '.mpg', '.mpeg', '.ts', '.m2ts', '.webm',
      '.flv', '.wmv', '.rm', '.rmvb', '.3gp', '.m4v', '.mp3', '.m4a', '.aac',
      '.flac', '.wav', '.ogg', '.opus', '.ac3', '.wma', '.ape'].indexOf(ext) >= 0;
  }

  static joinDocumentUri(folderUri: string, name: string): string {
    const root = folderUri.endsWith('/') ? folderUri.substring(0, folderUri.length - 1) : folderUri;
    const safeName = name.replace(/[\\/:*?"<>|]/g, '_');
    return `${root}/${encodeURIComponent(safeName)}`;
  }

  static async pickSave(context: common.UIAbilityContext, fileName: string, suffixChoices: string[]): Promise<string | undefined> {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [fileName];
    options.fileSuffixChoices = suffixChoices;
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris === undefined || uris.length === 0) {
      return undefined;
    }
    return uris[0];
  }

  static async pickSaveMany(context: common.UIAbilityContext, fileNames: string[]): Promise<string[]> {
    if (fileNames.length === 0) {
      return [];
    }
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = fileNames;
    const uris = await new picker.DocumentViewPicker(context).save(options);
    return uris ?? [];
  }

  static async prepareDateOutputFolder(context: common.UIAbilityContext): Promise<OutputFolder | undefined> {
    const now = new Date();
    const dateName = `${now.getFullYear()}.${now.getMonth() + 1}.${now.getDate()}`;
    const options = new picker.DocumentSaveOptions();
    options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris === undefined || uris.length === 0) {
      return undefined;
    }
    const rootUri = uris[0].endsWith('/') ? uris[0].substring(0, uris[0].length - 1) : uris[0];
    const root = new OutputFolder();
    root.uri = rootUri;
    root.path = new fileUri.FileUri(rootUri).path;
    const datePath = `${root.path}/${dateName}`;
    const dateUri = `${rootUri}/${dateName}`;
    const actualPath = FileService.ensureDateFolder(datePath, dateUri);
    if (actualPath.length > 0 && FileService.testFolderWrite(actualPath)) {
      root.path = actualPath;
      root.uri = dateUri;
    }
    return root;
  }

  private static testFolderWrite(folderPath: string): boolean {
    const probe = `${folderPath}/.write_probe_${Date.now()}.tmp`;
    let fd = -1;
    try {
      fd = fs.openSync(probe, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC).fd;
      fs.writeSync(fd, 'ok');
      fs.closeSync(fd);
      fd = -1;
      fs.unlinkSync(probe);
      return true;
    } catch (err) {
      return false;
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (err) {
        }
      }
      try {
        fs.unlinkSync(probe);
      } catch (err) {
      }
    }
  }

  static ensureOutputFolder(folder: OutputFolder): string {
    try {
      fs.accessSync(folder.path);
      return folder.path;
    } catch (err) {
    }
    return FileService.ensureDateFolder(folder.path, folder.uri);
  }

  private static ensureDateFolder(datePath: string, dateUri: string): string {
    try {
      fs.accessSync(datePath);
      return datePath;
    } catch (accessErr) {
      // The date folder does not exist yet.
    }
    try {
      fs.mkdirSync(datePath, true);
      return datePath;
    } catch (pathErr) {
      try {
        fs.mkdirSync(dateUri, true);
        const uriPath = new fileUri.FileUri(dateUri).path;
        fs.accessSync(uriPath);
        return uriPath;
      } catch (uriErr) {
        return '';
      }
    }
  }

  static safeNameFromUri(uri: string): string {
    let name = uri.split('/').pop() ?? 'input';
    name = name.split('?')[0];
    try {
      name = decodeURIComponent(name);
    } catch (err) {
      // Keep the raw name when the URI is not URI-encoded.
    }
    name = name.replace(/[\\/:*?"<>|]/g, '_').trim();
    if (name.length === 0) {
      return 'input';
    }
    return name;
  }

  static makeSandboxInputPath(context: common.UIAbilityContext, fileName: string): string {
    const workDir = `${context.filesDir}/work`;
    FileService.ensureDir(workDir);
    return `${workDir}/input_${Date.now()}_${fileName}`;
  }

  private static pathSeq: number = 0;

  static makeSandboxOutputPath(context: common.UIAbilityContext, ext: string): string {
    const workDir = `${context.cacheDir}/transcode`;
    FileService.ensureDir(workDir);
    FileService.pathSeq = (FileService.pathSeq + 1) % 100000;
    return `${workDir}/output_${Date.now()}_${FileService.pathSeq}.${ext}`;
  }

  static makeOutputName(inputName: string, ext: string): string {
    const dot = inputName.lastIndexOf('.');
    const base = dot > 0 ? inputName.substring(0, dot) : inputName;
    return `${base}_out_${Date.now()}.${ext}`;
  }

  static ensureDir(path: string): void {
    try {
      fs.mkdirSync(path, true);
    } catch (err) {
      // mkdirSync with recursion is allowed to fail when the directory already exists.
    }
  }

  static async copyUriToSandbox(uri: string, destPath: string,
    onProgress?: CopyProgressCallback, isCancelled?: CancelCheck): Promise<void> {
    const parent = destPath.substring(0, destPath.lastIndexOf('/'));
    FileService.ensureDir(parent);
    let srcFd = -1;
    let dstFd = -1;
    try {
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      srcFd = src.fd;
      const dst = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      dstFd = dst.fd;
      await FileService.pump(srcFd, dstFd, onProgress, isCancelled);
    } finally {
      FileService.closeQuietly(srcFd);
      FileService.closeQuietly(dstFd);
    }
  }

  static async copySandboxToDocumentPath(srcPath: string, destUri: string): Promise<void> {
    try {
      await fs.copyFile(srcPath, destUri);
    } catch (err) {
      await FileService.copySandboxToUri(srcPath, destUri);
    }
  }

  static async copySandboxToUri(srcPath: string, destUri: string,
    onProgress?: CopyProgressCallback, isCancelled?: CancelCheck): Promise<void> {
    let srcFd = -1;
    let dstFd = -1;
    try {
      const src = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
      srcFd = src.fd;
      try {
        const dst = fs.openSync(destUri, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        dstFd = dst.fd;
      } catch (err) {
        const dst = fs.openSync(destUri,
          fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        dstFd = dst.fd;
      }
      await FileService.pump(srcFd, dstFd, onProgress, isCancelled);
      fs.fsyncSync(dstFd);
    } finally {
      FileService.closeQuietly(srcFd);
      FileService.closeQuietly(dstFd);
    }
  }

  static getFileSize(path: string): number {
    try {
      return fs.statSync(path).size;
    } catch (err) {
      return 0;
    }
  }

  static cleanup(paths: string[]): void {
    for (const path of paths) {
      try {
        fs.unlinkSync(path);
      } catch (err) {
        // Best-effort cleanup; the file may have been removed already.
      }
    }
  }

  private static async pump(srcFd: number, dstFd: number,
    onProgress?: CopyProgressCallback, isCancelled?: CancelCheck): Promise<void> {
    const total = fs.statSync(srcFd).size;
    const buffer = new ArrayBuffer(COPY_BUFFER_SIZE);
    let copied = 0;
    let lastReport = 0;
    while (true) {
      if (isCancelled !== undefined && isCancelled()) {
        throw new Error('copy cancelled');
      }
      const readBytes = await fs.read(srcFd, buffer);
      if (readBytes <= 0) {
        break;
      }
      await fs.write(dstFd, buffer, { length: readBytes });
      copied += readBytes;
      const now = Date.now();
      if (onProgress !== undefined && (now - lastReport >= 100 || copied === total)) {
        onProgress({ copied: copied, total: total });
        lastReport = now;
      }
    }
    if (total > 0 && copied !== total) {
      throw new Error(`拷贝不完整: ${copied}/${total}`);
    }
  }

  private static closeQuietly(fd: number): void {
    if (fd < 0) {
      return;
    }
    try {
      fs.closeSync(fd);
    } catch (err) {
      // The file descriptor may already be closed.
    }
  }
}