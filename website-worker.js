// Cloudflare asks this only for what is no file of the website.
export default {
  fetch(request) {
    const { origin, pathname } = new URL(request.url)
    if (pathname === "/" || pathname === "/vibediff") return Response.redirect(`${origin}/vibediff/`, 302)
    return new Response("Not found", { status: 404 })
  }
}
