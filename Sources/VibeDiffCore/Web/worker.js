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

// What Claude does while the page is closed. A browser takes the permission back from who shows nothing.
addEventListener("push", event => {
  let given = {}
  try { given = event.data.json() } catch {}
  const { title = "VibeDiff", body = "Claude needs you", path = "", chat = "" } = given
  event.waitUntil(registration.showNotification(title, { body, tag: chat, renotify: !!chat, icon: "/remote.png", data: { path, chat } }))
})

addEventListener("notificationclick", event => {
  event.notification.close()
  event.waitUntil(show(event.notification.data ?? {}))
})

async function show({ path, chat }) {
  const [page] = await clients.matchAll({ type: "window", includeUncontrolled: true })
  if (!page) return clients.openWindow(path ? `/?at=${encodeURIComponent(path)}&chat=${encodeURIComponent(chat)}` : "/")
  page.postMessage({ path, chat })
  return page.focus()
}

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
