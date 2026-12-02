import { lazy, Suspense, useEffect } from "react";
import { Redirect, Route, Switch, useLocation } from "wouter";
import ErrorBoundary from "./components/ErrorBoundary";
import CookieBanner from "./components/CookieBanner";

import Home from "./pages/Home";
import Automation from "./pages/Automation";
import Software from "./pages/Software";
import Platform from "./pages/Platform";
import Maintenance from "./pages/Maintenance";
import Services from "./pages/Services";
import HowWeWork from "./pages/HowWeWork";
import About from "./pages/About";
import AuditPage from "./pages/AuditPage";
import AuditThanks from "./pages/AuditThanks";
import Contact from "./pages/Contact";
import PrivacyPolicy from "./pages/PrivacyPolicy";
import CookiePolicy from "./pages/CookiePolicy";
import TermsOfService from "./pages/TermsOfService";
import LegalNotice from "./pages/LegalNotice";
import AuditConditions from "./pages/AuditConditions";
import NotFound from "./pages/NotFound";
import { Shell } from "./site/components/Shell";

/* Páginas fuera del recorrido comercial: se cargan bajo demanda. */
const AuthRoute = lazy(() => import("./pages/AuthRoute"));
const UserGuide = lazy(() => import("./pages/UserGuide"));

function Loading() {
  return <div aria-busy="true" className="min-h-screen bg-ground" />;
}

/*
 * Rutas públicas. El prerender (scripts/prerender.mjs) genera HTML estático
 * para las rutas con prerender: true en site/seo.ts.
 *
 * URLs antiguas: también están como 301 en vercel.json; estas solo cubren la
 * navegación cliente.
 */
const REDIRECTS: [string, string][] = [
  ["/servicios/automatizacion-de-procesos", "/automatizacion"],
  ["/servicios/automatizacion-con-ia", "/automatizacion"],
  ["/servicios/inteligencia-artificial", "/automatizacion"],
  ["/servicios/diseno-web", "/software"],
  ["/servicios/desarrollo-web", "/software"],
  ["/servicios/mantenimiento-y-soporte", "/mantenimiento"],
];

export function AppRoutes() {
  return (
    <Switch>
      <Route path="/" component={Home} />
      <Route path="/automatizacion" component={Automation} />
      <Route path="/software" component={Software} />
      <Route path="/plataforma" component={Platform} />
      <Route path="/mantenimiento" component={Maintenance} />
      <Route path="/servicios" component={Services} />
      <Route path="/como-trabajamos" component={HowWeWork} />
      <Route path="/quienes-somos" component={About} />
      <Route path="/auditoria-gratuita" component={AuditPage} />
      <Route path="/auditoria-gratuita/gracias" component={AuditThanks} />
      <Route path="/contacto" component={Contact} />

      <Route path="/condiciones-auditoria-gratuita" component={AuditConditions} />
      <Route path="/politica-privacidad" component={PrivacyPolicy} />
      <Route path="/politica-cookies" component={CookiePolicy} />
      <Route path="/terminos" component={TermsOfService} />
      <Route path="/aviso-legal" component={LegalNotice} />

      <Route path="/auth">
        <Suspense fallback={<Loading />}>
          <AuthRoute />
        </Suspense>
      </Route>
      <Route path="/guia-usuario">
        <Suspense fallback={<Loading />}>
          <UserGuide />
        </Suspense>
      </Route>

      {REDIRECTS.map(([from, to]) => (
        <Route key={from} path={from}>
          <Redirect to={to} replace />
        </Route>
      ))}

      <Route component={NotFound} />
    </Switch>
  );
}

export default function App() {
  const [location] = useLocation();
  const bare = location === "/auth" || location.startsWith("/auth/");

  useEffect(() => {
    // Restauración de scroll usada por la página de acceso.
    const savedScroll = sessionStorage.getItem("modira_restore_scroll");
    if (!savedScroll) return;
    sessionStorage.removeItem("modira_restore_scroll");
    const scrollY = Number(savedScroll);
    if (!Number.isFinite(scrollY)) return;
    requestAnimationFrame(() =>
      requestAnimationFrame(() => window.scrollTo({ top: scrollY, behavior: "instant" as ScrollBehavior }))
    );
  }, []);

  return (
    <ErrorBoundary>
      <Shell bare={bare}>
        <AppRoutes />
      </Shell>
      <CookieBanner />
    </ErrorBoundary>
  );
}
