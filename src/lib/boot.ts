/**
 * Único script en línea del sitio. Se ejecuta antes de pintar:
 *  1. Marca .js (para los revelados progresivos sin romper la versión sin JS).
 *  2. Aplica el tema guardado o el del sistema (evita el parpadeo claro/oscuro).
 *  3. Define gtag y fija Consent Mode v2 en "denegado" por defecto.
 *     gtag.js NO se descarga aquí: solo tras consentimiento (src/lib/analytics.ts).
 *
 * Su hash SHA-256 está en la CSP de vercel.json. Si cambias este texto,
 * `npm test` falla y te da el hash nuevo para actualizar vercel.json.
 */
export const BOOT_SCRIPT =
  "(function(){var d=document.documentElement;d.classList.add('js');try{var t=localStorage.getItem('modira-theme');if(t!=='light'&&t!=='dark'){t=window.matchMedia('(prefers-color-scheme: light)').matches?'light':'dark'}if(t==='light')d.classList.add('light')}catch(e){}window.dataLayer=window.dataLayer||[];window.gtag=function(){window.dataLayer.push(arguments)};window.gtag('consent','default',{analytics_storage:'denied',ad_storage:'denied',ad_user_data:'denied',ad_personalization:'denied',wait_for_update:500})})();";
