import { defineConfig } from "vite";
import { resolve } from "node:path";

const rootDir = import.meta.dirname;

export default defineConfig({
  define: { __ATELIER_VERSION__: JSON.stringify(process.env.npm_package_version ?? "dev") },
  resolve: {
    alias: {
      "@core": resolve(rootDir, "../atelier-core/src"),
    },
  },
  server: {
    port: 5173,
    strictPort: true,
    fs: {
      allow: [resolve(rootDir, "..")],
    },
  },
  build: {
    target: "safari16",
    outDir: "dist",
    emptyOutDir: true,
  },
  clearScreen: false,
});
