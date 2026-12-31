import { writeFile } from 'node:fs/promises';
await writeFile(new URL('../app/build-info.json', import.meta.url), `${JSON.stringify({ builtAt: new Date().toISOString() })}\n`, 'utf8');
