// Calls the backend through the same origin (nginx forwards /api/ to it).
const out = document.getElementById("out");

document.querySelectorAll("button[data-path]").forEach((button) => {
  button.addEventListener("click", async () => {
    const path = button.dataset.path;
    out.textContent = `GET ${path} ...`;
    try {
      const res = await fetch(path);
      const text = await res.text();
      try {
        out.textContent = `${res.status}\n${JSON.stringify(JSON.parse(text), null, 2)}`;
      } catch {
        out.textContent = `${res.status}\n${text}`;
      }
    } catch (e) {
      out.textContent = `failed: ${e.message}`;
    }
  });
});
