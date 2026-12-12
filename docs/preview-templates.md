# Preview templates

A preview template turns a link to one kind of page into a richer card in the
chat, for example a GitHub pull request with its state and diff size. It is a
JSON file ending in `.hlpreview.json`, written in any text editor and imported
in **Settings › Chat › Preview templates**. Hardline has no editor for them.

Templates are data only: no scripts, HTML or CSS. Colours are given by name, so
themes still decide how a card looks. Files over 64 KB are refused.

## Example

```json
{
  "hardline_preview": 1,
  "name": "Gitea pull request",
  "author": "you",
  "match": { "domains": ["git.example.org"], "path": "/{owner}/{repo}/pulls/{number}" },
  "fetch": "https://git.example.org/api/v1/repos/{owner}/{repo}/pulls/{number}",
  "fields": {
    "title": ["$.title", "og:title"],
    "state": ["$.merged|map: true=merged", "$.state"],
    "comments": "$.comments",
    "author": "$.user.login"
  },
  "card": [
    { "header": "{owner}/{repo} · PR #{number}" },
    { "title": "{title}" },
    { "row": [
      { "badge": "{state}", "color": { "open": "green", "closed": "red", "merged": "purple" } },
      { "stat": "{comments}", "icon": "comment" },
      { "text": "by {author}", "color": "muted" }
    ] }
  ]
}
```

The built-in templates (GitHub pull request and issue, YouTube video, Wikipedia
article) use the same format. **Export…** next to one saves its file.

## Keys

| Key | Required | Meaning |
| --- | --- | --- |
| `hardline_preview` | yes | Format version, always `1`. |
| `name` | yes | Shown in Settings. |
| `author` | no | For whoever shares the file. |
| `match.domains` | yes | Domains the template is for. A domain includes its subdomains. |
| `match.path` | no | One path pattern or a list. Default `/`. |
| `fetch` | no | One `https://` JSON URL on one of the template's domains. |
| `fields` | no | Named values for the card. |
| `card` | yes | The blocks of the card, top to bottom. |
| `edge` | no | Colour of the bar at the card's left edge. |

### Path patterns

- `/{owner}/{repo}/pull/{number}`: each `{name}` takes one path segment. The
  URL must have exactly these segments (a trailing `/` is fine).
- `/watch?v={id}`: query keys must be present; `{name}` takes the value.
- `youtu.be/{id}`: a domain in front limits the pattern to that domain.
- `{host}` is always available: the link's host name.

### Fields

A field is a source, or a list of sources tried in order until one gives a
value:

- `$.a.b[0].c`: a value from the fetched JSON.
- `og:title`: an Open Graph tag of the page.
- `url:number`: a placeholder from the path pattern (they can also be used
  directly in the card as `{number}`).

Filters follow a source with `|`:

- `|before: by `: the text before the marker (everything if it is missing).
- `|after: by `: the text after the marker (nothing if it is missing).
- `|map: true=merged, false=`: replace listed values; anything else gives
  nothing, so the next source is tried.

Text after the colon is taken literally, spaces included.

### Card blocks

Text in blocks can use `{field}` placeholders. A block whose placeholder has no
value is left out rather than shown half-filled. `{field|duration}` formats
seconds or ISO 8601 durations as `12:07`; `{field|number}` shortens counts to
`12.3k`.

| Block | Options |
| --- | --- |
| `{ "header": "…" }` | Small line on top. |
| `{ "title": "…" }` | Link-coloured title, two lines at most. |
| `{ "text": "…" }` | `lines` (1–8, default 3), `color`. |
| `{ "row": [ … ] }` | Items side by side: `text`, `badge`, `diff`, `stat`. |
| `{ "badge": "…" }` | `color`: a name, or an object from value to name. |
| `{ "diff": ["+{added}", "−{removed}"] }` | Green and red. |
| `{ "stat": "…" }` | `icon`: comment, star, fork, eye, download, heart, clock, user, tag, issue, check, play. |
| `{ "thumbnail": "{image}" }` | `size`: `wide` (16:9 under the text) or `square` (beside it); `play`: true; `corner`: small label. |

Colour names: green, red, yellow, purple, blue, accent, muted, link, text.

## Where the data comes from

- **Via homeserver:** the server only returns Open Graph tags. The template uses
  its `og:` sources and skips `fetch`, so list a JSON source first and an
  `og:` source after it to keep the card's layout.
- **Load myself:** Hardline loads the page and, if the template has `fetch`,
  the JSON URL. Both must be allowed by the site lists in
  Settings › Chat › Link previews. The site sees your IP address.

## Which template is used

1. The most exact match: longer matching domain, then more fixed path parts,
   then more parts.
2. On a tie, an imported template beats a built-in one.
3. Two imported templates that match the same links are both marked
   **Conflict** in Settings; the higher one in the list is used. Move it up or
   switch the other off.
