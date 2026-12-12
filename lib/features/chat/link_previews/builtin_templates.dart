// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The templates Hardline comes with, written in the same format as an
/// imported file so they double as examples (Export gives the file).
library;

const builtInTemplateSources = <String, String>{
  'github-pull-request': r'''
{
  "hardline_preview": 1,
  "name": "GitHub pull request",
  "author": "Hardline",
  "match": { "domains": ["github.com"], "path": "/{owner}/{repo}/pull/{number}" },
  "fetch": "https://api.github.com/repos/{owner}/{repo}/pulls/{number}",
  "fields": {
    "title": ["$.title", "og:title|before: by "],
    "state": ["$.merged|map: true=merged", "$.state"],
    "added": "$.additions",
    "removed": "$.deletions",
    "files": "$.changed_files",
    "author": ["$.user.login", "og:title|after: by |before: ·"]
  },
  "card": [
    { "header": "{owner}/{repo} · Pull request #{number}" },
    { "title": "{title}" },
    { "row": [
      { "badge": "{state}", "color": { "open": "green", "closed": "red", "merged": "purple" } },
      { "diff": ["+{added}", "−{removed}"] },
      { "text": "{files} files" },
      { "text": "by {author}", "color": "muted" }
    ] }
  ]
}
''',
  'github-issue': r'''
{
  "hardline_preview": 1,
  "name": "GitHub issue",
  "author": "Hardline",
  "match": { "domains": ["github.com"], "path": "/{owner}/{repo}/issues/{number}" },
  "fetch": "https://api.github.com/repos/{owner}/{repo}/issues/{number}",
  "fields": {
    "title": ["$.title", "og:title|before: · Issue #"],
    "state": "$.state",
    "comments": "$.comments",
    "author": "$.user.login"
  },
  "card": [
    { "header": "{owner}/{repo} · Issue #{number}" },
    { "title": "{title}" },
    { "row": [
      { "badge": "{state}", "color": { "open": "green", "closed": "purple" } },
      { "stat": "{comments}", "icon": "comment" },
      { "text": "by {author}", "color": "muted" }
    ] }
  ]
}
''',
  'youtube-video': r'''
{
  "hardline_preview": 1,
  "name": "YouTube video",
  "author": "Hardline",
  "edge": "red",
  "match": {
    "domains": ["youtube.com", "youtu.be"],
    "path": ["/watch?v={id}", "/shorts/{id}", "youtu.be/{id}"]
  },
  "fields": {
    "title": "og:title",
    "image": "og:image",
    "length": "og:video:duration"
  },
  "card": [
    { "header": "YouTube" },
    { "title": "{title}" },
    { "thumbnail": "{image}", "size": "wide", "play": true, "corner": "{length|duration}" }
  ]
}
''',
  'wikipedia-article': r'''
{
  "hardline_preview": 1,
  "name": "Wikipedia article",
  "author": "Hardline",
  "match": { "domains": ["wikipedia.org"], "path": "/wiki/{page}" },
  "fetch": "https://{host}/api/rest_v1/page/summary/{page}",
  "fields": {
    "title": ["$.title", "og:title|before: – "],
    "text": ["$.extract", "og:description"],
    "image": ["$.thumbnail.source", "og:image"]
  },
  "card": [
    { "header": "Wikipedia" },
    { "title": "{title}" },
    { "text": "{text}", "lines": 2 },
    { "thumbnail": "{image}", "size": "square" }
  ]
}
''',
};
