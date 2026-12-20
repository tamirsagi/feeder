import Foundation
import FeederCore

let sid = UUID()

let rssFixture = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
<channel>
  <title>Claude Blog</title>
  <image><title>logo</title></image>
  <item>
    <title>Hello &amp; welcome</title>
    <link>https://example.com/a</link>
    <guid isPermaLink="false">guid-a</guid>
    <pubDate>Tue, 10 Jun 2025 14:30:00 GMT</pubDate>
    <description><![CDATA[<p>First <b>bold</b> paragraph &amp; more&nbsp;text.</p><p>Second</p>]]></description>
  </item>
  <item>
    <title>No guid</title>
    <link>https://example.com/b</link>
    <pubDate>Wed, 11 Jun 2025 09:00:00 +0200</pubDate>
  </item>
</channel>
</rss>
"""

let atomFixture = """
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <id>tag:github.com,2008:https://github.com/anthropics/claude-code/releases</id>
  <title>Release notes from claude-code</title>
  <updated>2025-06-12T10:00:00Z</updated>
  <entry>
    <id>tag:github.com,2008:Repository/1/v1.0.0</id>
    <updated>2025-06-12T10:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/anthropics/claude-code/releases/tag/v1.0.0"/>
    <title>v1.0.0</title>
    <content type="html">&lt;h2&gt;What's new&lt;/h2&gt;
&lt;ul&gt;&lt;li&gt;Added &lt;code&gt;--foo&lt;/code&gt;&lt;/li&gt;&lt;li&gt;Fixed bug&lt;/li&gt;&lt;/ul&gt;</content>
    <author><name>octocat</name></author>
  </entry>
</feed>
"""

