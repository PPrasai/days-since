# public/

Static files the web server hands out as they are.

### src/public/400.html
<!-- sha: e4611b7ecd95 -->

The page Rails shows for a bad request, as plain HTML so it works even when the app is broken.

### src/public/404.html
<!-- sha: 6f48aec35400 -->

The "page not found" page, as static HTML.

### src/public/406-unsupported-browser.html
<!-- sha: 37e250b92c48 -->

The page shown when `allow_browser` turns away an old browser.

### src/public/422.html
<!-- sha: f91269998d46 -->

The page shown when a request is rejected, for example a failed form token.

### src/public/500.html
<!-- sha: 0e135e717e9d -->

The page shown when the app crashes. It is plain HTML so it can be served even when Rails is down.

### src/public/robots.txt
<!-- sha: 2f15987e4606 -->

Tells search engines what they may crawl. It is empty, which allows everything.

