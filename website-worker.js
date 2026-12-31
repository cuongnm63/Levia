// Cloudflare asks this only for what is no file of the website.
export default {
  fetch(request) {
    const { pathname, search } = new URL(request.url)
    if (pathname === "/" || pathname === "/levia") return Response.redirect("https://codebyc.com/levia/", 302)
    // The app was called VibeDiff until 1.8.4, and links to its page are out there.
    if (/^\/vibediff(\/|$)/.test(pathname)) return Response.redirect("https://codebyc.com/levia/" + pathname.slice(10) + search, 301)
    return new Response("Not found", { status: 404 })
  }
}
