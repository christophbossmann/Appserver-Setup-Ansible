// Starter backend (Node, plain http): two API calls — edit freely, it is your project now.
const http = require("node:http");
const { Client } = require("pg");

function send(res, status, body) {
  res.writeHead(status, { "Content-Type": "application/json" });
  res.end(JSON.stringify(body));
}

http
  .createServer(async (req, res) => {
    if (req.method === "GET" && req.url === "/api/hello") {
      return send(res, 200, { message: "Hello from Node" });
    }
    if (req.method === "GET" && req.url === "/api/db") {
      // the connection comes from PGHOST, PGUSER, PGPASSWORD, PGDATABASE (compose.yaml)
      if (!process.env.PGHOST) return send(res, 200, { database: "none" });
      const client = new Client({ connectionTimeoutMillis: 5000 });
      try {
        await client.connect();
        // table greeting: created by the Liquibase changeset db/changelog/001-greeting.sql
        const r = await client.query(
          "SELECT version(), now() AS time, (SELECT message FROM greeting ORDER BY id LIMIT 1) AS greeting",
        );
        const row = r.rows[0];
        return send(res, 200, { database: "postgres", greeting: row.greeting, version: row.version, time: row.time });
      } catch (e) {
        return send(res, 500, { error: e.message });
      } finally {
        await client.end().catch(() => {});
      }
    }
    send(res, 404, { error: "not found" });
  })
  .listen(8000, "0.0.0.0", () => console.log("backend listening on :8000"));
