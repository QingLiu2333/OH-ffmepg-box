import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import fs from '@ohos.file.fs';

const COPY_BUFFER_SIZE = 4 * 1024 * 1024;

export class PickedFile {
  uri: string = '';
  name: string = '';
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
        const dst = fs.openSync(destUri, fs.OpenMode.WRITE_ONLY);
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