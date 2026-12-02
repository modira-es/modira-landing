import express, { type Express } from "express";
import fs from "fs";
import { type Server } from "http";
import { nanoid } from "nanoid";
import path from "path";
import { createServer as createViteServer } from "vite";
import viteConfig from "../../vite.config";

export async function setupVite(app: Express, server: Server) {
  const serverOptions = {
    middlewareMode: true,
    hmr: { server },
    allowedHosts: true as const,
  };

  const vite = await createViteServer({
    ...viteConfig,
    configFile: false,
    server: serverOptions,
    appType: "custom",
  });

  app.use(vite.middlewares);
  app.use("*", async (req, res, next) => {
    const url = req.originalUrl;

    try {
      const clientTemplate = path.resolve(
        import.meta.dirname,
        "../..",
        "client",
        "index.html"
      );

      // always reload the index.html file from disk incase it changes
      let template = await fs.promises.readFile(clientTemplate, "utf-8");
      template = template.replace(
        `src="/src/main.tsx"`,
        `src="/src/main.tsx?v=${nanoid()}"`
      );
      const page = await vite.transformIndexHtml(url, template);
      res.status(200).set({ "Content-Type": "text/html" }).end(page);
    } catch (e) {
      vite.ssrFixStacktrace(e as Error);
      next(e);
    }
  });
}

export function serveStatic(app: Express) {
  const distPath =
    process.env.NODE_ENV === "development"
      ? path.resolve(import.meta.dirname, "../..", "dist", "public")
      : path.resolve(import.meta.dirname, "public");
  if (!fs.existsSync(distPath)) {
    console.error(
      `Could not find the build directory: ${distPath}, make sure to build the client first`
    );
  }

  // Igual que Vercel: /servicios → servicios/index.html prerenderizado, sin
  // redirección a la barra final.
  app.use(express.static(distPath, { redirect: false }));
  app.use((req, res, next) => {
    if (req.method !== "GET" && req.method !== "HEAD") return next();
    let clean: string;
    try {
      clean = path.normalize(decodeURIComponent(req.path)).replace(/^[\\/]+/, "");
    } catch {
      return next();
    }
    if (clean.includes("..")) return next();
    const candidate = path.resolve(distPath, clean, "index.html");
    if (candidate.startsWith(distPath) && fs.existsSync(candidate)) return res.sendFile(candidate);
    next();
  });

  // Cualquier otra ruta es un 404 real (el HTML prerenderizado de NotFound).
  app.use("*", (_req, res) => {
    const notFound = path.resolve(distPath, "404.html");
    if (fs.existsSync(notFound)) {
      res.status(404).sendFile(notFound);
    } else {
      res.sendFile(path.resolve(distPath, "index.html"));
    }
  });
}
