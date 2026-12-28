"use strict"

// Only so that the app opens without the Mac, to say so. Nothing of a project is kept.
const shell = ["/", "/remote.css", "/remote.js", "/project.js", "/remote.png"]

addEventListener("install", event => {
  skipWaiting()
  event.waitUntil(caches.open("shell").then(cache => cache.addAll(shell)))
})
addEventListener("activate", event => event.waitUntil(clients.claim()))

addEventListener("fetch", event => {
  const { pathname, origin } = new URL(event.request.url)
  if (event.request.method !== "GET" || origin !== location.origin || !shell.includes(pathname)) return
  event.respondWith(answer(event.request, pathname))
})

async function answer(request, path) {
  const cache = await caches.open("shell")
  try {
    const fresh = await fetch(request, { signal: AbortSignal.timeout(4000) })
    if (fresh.ok) await cache.put(path, fresh.clone())
    return fresh
  } catch (error) {
    const kept = await cache.match(path)
    if (kept) return kept
    throw error
  }
}
