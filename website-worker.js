// Cloudflare asks this only for what is no file of the website.
export default {
  fetch(request) {
    const { pathname } = new URL(request.url)
    if (pathname === "/" || pathname === "/vibediff") return Response.redirect("https://codebyc.com/vibediff/", 302)
    return new Response("Not found", { status: 404 })
  }
}
