// Prints the cloth of each id given, as the web page draws it: raw RGBA, one
// after another. `test/web_page_test.dart` holds it against the app's own.
import { readFileSync } from 'node:fs';

// A browser has this, Node does not.
globalThis.matchMedia = () => ({ matches: false, addEventListener() {} });

const code = readFileSync(new URL('../assets/web/cloth.js', import.meta.url));
const { design, paintCloth } = await import(
  `data:text/javascript;base64,${code.toString('base64')}`);
for (const id of process.argv.slice(2)) {
  process.stdout.write(Buffer.from(paintCloth(design(id)).buffer));
}
