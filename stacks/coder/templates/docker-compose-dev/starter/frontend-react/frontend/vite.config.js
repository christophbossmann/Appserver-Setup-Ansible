import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// `npm run dev` (hot reload, port 5173) forwards /api/ to the backend on port 8000;
// the container build (Dockerfile) serves the built files with nginx instead.
export default defineConfig({
  plugins: [react()],
  server: {
    host: true,
    proxy: { "/api": "http://localhost:8000" },
  },
});
