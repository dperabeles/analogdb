// Tools that read production refuse to run unless the Supabase CLI working
// directory they are given is linked to the production project. A directory
// linked to staging, or not linked at all, is refused before any query.
import { readFileSync } from 'node:fs';
import path from 'node:path';

export const PRODUCTION_REF = 'dqjjxxqruxxfsfoejdzl';

export function assertProductionLinked(dir) {
  if (typeof dir !== 'string' || dir === '') throw new Error('A --linked-dir linked to production is required');
  let ref;
  try {
    ref = readFileSync(path.join(dir, 'supabase', '.temp', 'project-ref'), 'utf8').trim();
  } catch {
    throw new Error(`Not a linked directory (no supabase/.temp/project-ref): ${dir}`);
  }
  if (ref !== PRODUCTION_REF) throw new Error(`Linked directory is not production (project-ref ${ref || 'empty'})`);
}
