#!/usr/bin/env python3
import os
import sys
from datetime import datetime, timezone

if len(sys.argv) != 7:
    sys.exit("usage: append-appcast.py <appcast.xml> <version> <build> <size> <url> <signature>")

appcast_path, version, build, size, url, signature = sys.argv[1:7]
pub_date = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S %z")

item = f"""    <item>
      <title>Version {version}</title>
      <pubDate>{pub_date}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <enclosure
        url="{url}"
        {signature}
        type="application/octet-stream"/>
    </item>"""

if os.path.exists(appcast_path):
    with open(appcast_path, "r", encoding="utf-8") as f:
        content = f.read()
    content = content.replace("</channel>", item + "\n  </channel>")
else:
    content = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Tally Updates</title>
    <link>https://mikaelweiss.github.io/tally-releases/</link>
    <description>Tally macOS update feed.</description>
    <language>en</language>
{item}
  </channel>
</rss>
"""

with open(appcast_path, "w", encoding="utf-8") as f:
    f.write(content)
