import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Store the marker with the n8n database so restarts preserve any edits or deletions.
const marker = '/home/node/.n8n/.examples-imported';
// Honor the previous marker so upgrades preserve deleted examples too.
const legacyMarker = '/home/node/.n8n/.source-bridge-examples-imported';
const source = '/workflows';

if (!existsSync(marker) && !existsSync(legacyMarker)) {
  const files = readdirSync(source).filter(name => name.endsWith('.json')).sort();
  const workflows = files.map(name => ({ name, ...JSON.parse(readFileSync(join(source, name), 'utf8')) }));
  const listed = execFileSync('n8n', ['list:workflow', '--onlyId'], { encoding: 'utf8' });
  const existingIds = new Set(listed.split(/\r?\n/).map(line => line.trim()));
  // The import command can replace an existing workflow with the same ID.
  const missing = files.filter((_, index) => !existingIds.has(workflows[index].id));

  if (missing.length) {
    const staging = mkdtempSync(join(tmpdir(), 'workflows-'));
    try {
      for (const file of missing) copyFileSync(join(source, file), join(staging, file));
      execFileSync('n8n', ['import:workflow', '--separate', `--input=${staging}`], { stdio: 'inherit' });
    } finally {
      rmSync(staging, { recursive: true, force: true });
    }
  }

  writeFileSync(marker, '');
}
