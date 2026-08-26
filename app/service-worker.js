// Service worker mínimo: solo existe para que el navegador considere la
// app "instalable" (PWA) y para que el shell (HTML/CSS/JS/íconos) abra
// rápido y funcione si por un instante se corta la conexión. Los datos
// (pedidos, adjuntos, comentarios) siempre van directo a Supabase y NO
// se cachean acá — no hay soporte offline real de datos, a propósito:
// mostrar datos viejos como si fueran actuales en una cola de pedidos
// compartida sería peor que mostrar "sin conexión".

const CACHE_NAME = "bajadas-shell-v1";
const SHELL_FILES = ["./index.html", "./manifest.json", "./icons/icon-192.png", "./icons/icon-512.png"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(SHELL_FILES)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE_NAME).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);

  // Nunca intervenir pedidos a Supabase (API, auth, storage, realtime) ni a
  // otros orígenes (fuentes de Google, etc): siempre van directo a la red.
  if (url.origin !== self.location.origin) return;
  if (event.request.method !== "GET") return;

  // Shell propio: network-first con fallback a caché (para que un
  // deploy nuevo se vea apenas haya conexión, pero siga abriendo sin
  // conexión con la última versión que se pudo cachear).
  event.respondWith(
    fetch(event.request)
      .then((response) => {
        const copy = response.clone();
        caches.open(CACHE_NAME).then((cache) => cache.put(event.request, copy));
        return response;
      })
      .catch(() => caches.match(event.request).then((cached) => cached || caches.match("./index.html")))
  );
});
