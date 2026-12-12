import { useState } from "react";

// Starter frontend (React + Vite) — edit freely, it is your project now.
// Calls the backend through the same origin (nginx, or the Vite dev proxy, forwards /api/).
export default function App() {
  const [out, setOut] = useState("Click a button.");

  async function call(path) {
    setOut(`GET ${path} ...`);
    try {
      const res = await fetch(path);
      const text = await res.text();
      try {
        setOut(`${res.status}\n${JSON.stringify(JSON.parse(text), null, 2)}`);
      } catch {
        setOut(`${res.status}\n${text}`);
      }
    } catch (e) {
      setOut(`failed: ${e.message}`);
    }
  }

  return (
    <main style={{ fontFamily: "system-ui, sans-serif", maxWidth: "40rem", margin: "3rem auto", padding: "0 1rem" }}>
      <h1>Hello world</h1>
      <button onClick={() => call("/api/hello")}>GET /api/hello</button>{" "}
      <button onClick={() => call("/api/db")}>GET /api/db</button>
      <pre style={{ background: "#f4f4f4", padding: "1rem", overflowX: "auto" }}>{out}</pre>
    </main>
  );
}
