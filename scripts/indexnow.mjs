/**
 * Avisa a IndexNow (Bing, Yandex, Seznam, Naver...) de las URLs del sitemap.
 * NO se ejecuta en el build: lánzalo a mano DESPUÉS de publicar en producción,
 * cuando https://www.modira.es/994dc7f6ae3101d9f8cac798fb6e3736.txt ya responda con la clave.
 *
 *   node scripts/indexnow.mjs            # todas las URLs del sitemap publicado
 *   node scripts/indexnow.mjs --dry-run  # solo muestra qué enviaría
 */
const HOST = "www.modira.es";
const KEY = "994dc7f6ae3101d9f8cac798fb6e3736"; // pública por diseño: es el contenido de public/994dc7f6ae3101d9f8cac798fb6e3736.txt
const KEY_LOCATION = `https://${HOST}/${KEY}.txt`;
const dryRun = process.argv.includes("--dry-run");

const get = async (url) => {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url} respondió ${res.status}`);
  return res.text();
};
const locs = (xml) => [...xml.matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => m[1].trim());

const keyText = (await get(KEY_LOCATION)).trim();
if (keyText !== KEY) throw new Error("La clave publicada no coincide: publica la web antes de avisar a IndexNow.");

const index = await get(`https://${HOST}/sitemap-index.xml`);
const urls = (await Promise.all(locs(index).map(async (s) => locs(await get(s))))).flat();
console.log(`${urls.length} URLs`);
if (dryRun) {
  console.log(urls.join("\n"));
  process.exit(0);
}
const res = await fetch("https://api.indexnow.org/indexnow", {
  method: "POST",
  headers: { "Content-Type": "application/json; charset=utf-8" },
  body: JSON.stringify({ host: HOST, key: KEY, keyLocation: KEY_LOCATION, urlList: urls }),
});
console.log(`IndexNow: ${res.status} ${res.statusText}`, res.status === 200 || res.status === 202 ? "(aceptado)" : await res.text());
