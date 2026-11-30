require "cgi"
require "json"
require "pathname"
require "rexml/document"
require "uri"

destination = Pathname.new(ARGV.fetch(0, "_site"))
origin = "https://mllab.fyi"

def check(condition, message)
  abort "SEO validation failed: #{message}" unless condition
end

def attributes(tag)
  tag.scan(/([\w:-]+)\s*=\s*["']([^"']*)["']/).to_h
end

def page_metadata(html, tag_name)
  html.scan(/<#{tag_name}\b[^>]*>/i).map { |tag| attributes(tag) }
end

def primary_url?(value, origin)
  uri = URI.parse(value)
  expected = URI.parse(origin)
  uri.scheme == expected.scheme && uri.host == expected.host &&
    uri.port == expected.port && uri.userinfo.nil?
rescue URI::InvalidURIError
  false
end

sitemap = REXML::Document.new(destination.join("sitemap.xml").read)
urls = REXML::XPath.match(sitemap, "//*[local-name()='loc']").map(&:text)
check(!urls.empty?, "sitemap is empty")
["/", "/privacy", "/blog/"].each do |path|
  check(urls.include?("#{origin}#{path}"), "sitemap is missing #{path}")
end

pages_checked = 0
urls.each do |url|
  check(primary_url?(url, origin), "sitemap URL uses a different origin: #{url}")
  path = CGI.unescape(URI.parse(url).path).delete_prefix("/")
  candidates = [destination.join(path)]
  candidates << destination.join(path, "index.html")
  candidates << destination.join("#{path}.html")
  file = candidates.find(&:file?)
  check(file, "sitemap URL has no generated file: #{url}")
  html = file.read
  next unless html.match?(/<!doctype html>/i)

  canonical = page_metadata(html, "link").select { |tag| tag["rel"] == "canonical" }
  check(canonical.length == 1, "#{url} must have exactly one canonical")
  check(canonical.first["href"] == url, "#{url} canonical does not match sitemap")
  og_urls = page_metadata(html, "meta").select { |tag| tag["property"] == "og:url" }
  check(og_urls.length == 1 && og_urls.first["content"] == url, "#{url} has incorrect og:url")
  check(html.scan(/<title\b/i).length == 1, "#{url} must keep a single title")
  structured_data = html.scan(/<script\b[^>]*type=["']application\/ld\+json["'][^>]*>(.*?)<\/script>/mi)
  check(!structured_data.empty?, "#{url} is missing structured SEO data")
  structured_data.each { |data| JSON.parse(data.first) }
  check(!html.include?("https://liddlelaboratory.com"), "#{url} still advertises the old domain")
  pages_checked += 1
end
check(pages_checked > 3, "expected blog posts and pages to have SEO metadata")

feed = REXML::Document.new(destination.join("feed.xml").read)
feed_urls = REXML::XPath.match(feed, "/rss/channel/link | /rss/channel/item/link | /rss/channel/item/guid").map(&:text)
self_url = REXML::XPath.first(feed, "/rss/channel/atom:link", { "atom" => "http://www.w3.org/2005/Atom" })
check(self_url, "RSS feed is missing its self link")
feed_urls << self_url.attributes["href"]
check(REXML::XPath.match(feed, "/rss/channel/item").any?, "RSS feed has no posts")
feed_urls.each { |url| check(primary_url?(url, origin), "feed URL uses a different origin: #{url}") }

robots = destination.join("robots.txt").read
check(robots.include?("Sitemap: #{origin}/sitemap.xml"), "robots.txt is missing the primary sitemap")
check(robots.include?("Allow: /"), "robots.txt must allow crawling")
check(!robots.match?(/^(?:Disallow|Host):/i), "robots.txt has stale crawl directives")
check(destination.join("CNAME").read.strip == URI.parse(origin).host, "CNAME must use the primary domain")

verification = "google06ec2ab0d971361e.html"
check(destination.join(verification).read == Pathname.new(verification).read, "Google verification file changed")
Pathname.new(".well-known").glob("**/*").select(&:file?).each do |source|
  check(destination.join(source).binread == source.binread, "#{source} changed or was not published")
end

puts "SEO validation passed: #{pages_checked} pages, #{urls.length} sitemap URLs, #{feed_urls.length} feed URLs, robots.txt, CNAME and verification files."
