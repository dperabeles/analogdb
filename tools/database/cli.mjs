import { realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

// True when the module at moduleUrl is the script node was started with.
// Compares real paths: a URL-encoded path or a symlinked folder (macOS /var
// is /private/var) must not make a CLI silently do nothing and exit 0.
export function isMain(moduleUrl) {
  if (!process.argv[1]) return false;
  try {
    return realpathSync(fileURLToPath(moduleUrl)) === realpathSync(process.argv[1]);
  } catch {
    return false;
  }
}
