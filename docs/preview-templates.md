# Preview templates

A preview template turns a link to one kind of page into a richer card in the
chat, for example a GitHub pull request with its state and diff size. It is a
JSON file ending in `.hlpreview.json`, written in any text editor and imported
in **Settings › Chat › Preview templates**. Hardline has no editor for them.

Templates are data only: no scripts, HTML or CSS. Colours are given by name, so
themes still decide how a card looks. Files over 64 KB are refused.

- [Example](#example) · [Writing a template](#writing-a-template) ·
  [Keys](#keys) · [More examples](#more-examples)
- [Where the data comes from](#where-the-data-comes-from) ·
  [Which template is used](#which-template-is-used)
- [Managing templates](#managing-templates) ·
  [Sharing templates](#sharing-templates) ·
  [When a template does not work](#when-a-template-does-not-work)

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

## Writing a template

1. Start from a file that is close: **Export…** a built-in template, or copy
   one of the examples on this page.
2. Set `match` to the links you want. Open such a link in a browser and copy
   the parts of its path that stay the same; the parts that change become
   `{placeholders}`.
3. Find the values. For Open Graph tags, look for `<meta property="og:…">` in
   the page source. For a JSON API, open the `fetch` URL in a browser and
   write the path to each value as `$.key.key[0]`.
4. Lay out the card from the blocks below.
5. Import the file. Send yourself a matching link to see the card. To change
   the template later, edit the file, import it again and delete the old copy:
   Hardline keeps the file as it was imported and does not watch it.

Imported files are checked right away; a mistake is reported with what is
wrong, and nothing is added.

## Keys

| Key | Required | Meaning |
| --- | --- | --- |
| `hardline_preview` | yes | Format version, always `1`. |
| `name` | yes | Shown in Settings. |
| `author` | no | For whoever shares the file. |
| `match.domains` | yes | Domains the template is for. A domain includes its subdomains. |
| `match.path` | no | One path pattern or a list. Default `/`. |
| `fetch` | no | One `https://` JSON URL on one of the template's domains. Placeholders like `{owner}` and `{host}` are filled in. |
| `fields` | no | Named values for the card. |
| `card` | yes | The blocks of the card, top to bottom. |
| `edge` | no | Colour of the bar at the card's left edge. |

### Path patterns

- `/{owner}/{repo}/pull/{number}`: each `{name}` takes one path segment. The
  URL must have exactly these segments (a trailing `/` is fine).
- `/watch?v={id}`: query keys must be present; `{name}` takes the value.
- `youtu.be/{id}`: a domain in front limits the pattern to that domain.
- `{host}` is always available: the link's host name.
- There is no wildcard. A placeholder matches exactly one segment, and the
  default path `/` matches only the start page. List several patterns to cover
  more kinds of links.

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

Notes:

- `|` always starts a new source or filter, so a marker cannot contain `|`.
- `map` ignores spaces around `,` and `=`. Numbers and true/false from JSON
  are compared as text: `true`, `12`.
- An empty value counts as no value.
- Pages without Open Graph tags still give `og:title` (from `<title>`) and
  `og:description` (from `<meta name="description">`) when Hardline loads the
  page itself.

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
`accent` follows the theme's accent colour. An unknown colour or icon name is
ignored, not an error.

A `badge` with a colour object looks up the badge's own text after the
placeholders are filled: `"color": { "open": "green" }` colours the badge green
when `{state}` is `open`.

A `thumbnail` takes an `https://` or `mxc://` image URL; anything else leaves
the block out. A relative `og:image` is made absolute first.

Inside a `row`, a `text` item is always one line. A row with no item left to
show is left out.

## More examples

A news site that only has Open Graph tags, with article links like
`https://news.example.com/2026/12/some-headline`:

```json
{
  "hardline_preview": 1,
  "name": "Example News",
  "author": "you",
  "edge": "blue",
  "match": { "domains": ["news.example.com"], "path": "/{year}/{month}/{slug}" },
  "fields": {
    "title": "og:title|before: – Example News",
    "summary": "og:description",
    "image": "og:image"
  },
  "card": [
    { "header": "Example News" },
    { "title": "{title}" },
    { "text": "{summary}", "lines": 4 },
    { "thumbnail": "{image}", "size": "wide" }
  ]
}
```

The page titles look like "Some headline – Example News", so `before:` keeps
only the headline.

A repository page with stars and forks from a JSON API, and two path patterns
for the same card:

```json
{
  "hardline_preview": 1,
  "name": "Forgejo repository",
  "author": "you",
  "match": {
    "domains": ["codeberg.org"],
    "path": ["/{owner}/{repo}", "/{owner}/{repo}/src/branch/{branch}"]
  },
  "fetch": "https://codeberg.org/api/v1/repos/{owner}/{repo}",
  "fields": {
    "about": ["$.description", "og:description"],
    "stars": "$.stars_count",
    "forks": "$.forks_count",
    "updated": "$.updated_at|before:T"
  },
  "card": [
    { "header": "Codeberg" },
    { "title": "{owner}/{repo}" },
    { "text": "{about}", "lines": 2 },
    { "row": [
      { "stat": "{stars|number}", "icon": "star" },
      { "stat": "{forks|number}", "icon": "fork" },
      { "text": "updated {updated}", "color": "muted" }
    ] }
  ]
}
```

Via the homeserver there is no JSON, so the stats row is left out and the card
shows the title and the `og:description`.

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

## Managing templates

**Settings › Chat › Preview templates** lists every template with its domains.
Each row can:

- **Switch** the template off and on. Built-in templates can be switched off
  but not deleted.
- **Move up / down** to decide between imported templates that conflict.
- **Duplicate** a template. The copy is named "… copy", counts as imported and
  so wins over a built-in original that matches the same links. Export the
  copy to edit it.
- **Export…** the file as it was imported.
- **Delete** an imported template.

A new import goes to the top of the list. Imported templates are stored in
Hardline's settings on this computer, not on the homeserver, so they are not
synced to your other devices.

## Sharing templates

A template is a single text file, so share it like any file:

- Send the `.hlpreview.json` file in a Matrix room. The other person saves it
  and imports it in Settings.
- Put it in a Git repository or a gist, so changes can be followed.
- Set `author`, so people know who to ask, and give the template a `name` that
  says which site and which kind of page it is for.

Before you import a template from someone else, read it. It is data and
cannot run code, but its `fetch` URL tells Hardline what to load from the
site, and that site then sees your IP address. `fetch` can only reach the
template's own domains, and only when the site lists in
Settings › Chat › Link previews allow it.

A shared template that overlaps with one you already have is marked
**Conflict**; keep the one you want higher in the list or switch the other off.

## When a template does not work

Import errors and what they mean:

| Message | Fix |
| --- | --- |
| That file is not valid JSON. | Check commas and quotes, e.g. with a JSON validator. |
| Not a preview template: “hardline_preview”: 1 is missing. | Add `"hardline_preview": 1`. |
| A template needs a “name” / a “match”. | Add the key. |
| “match” lists no domains. | Add at least one domain to `match.domains`. |
| A path must start with “/”. | Write `/watch?v={id}`, or `youtu.be/{id}` with a domain in front. |
| “fetch” must be an https:// URL. | Use `https://`; `http://` is refused. |
| Unknown source “…” | A source starts with `$`, `og:` or `url:`. Check for a `\|` inside a filter's text. |
| Unknown card block: … | Use one of the blocks listed above. |
| “card” lists no blocks. | Add at least one block. |

If the import works but no card appears:

- Check that the template is switched on and that the link matches a
  `match.path` exactly, without extra path segments.
- A more exact template may win. Built-in templates count too.
- Via the homeserver, `fetch` is skipped: give every field an `og:` source as
  well, or switch link previews to **Load myself**.
- With **Load myself**, the `fetch` host must be allowed in the site lists, and
  the `fetch` URL must stay on the template's domains.
- A block whose placeholder has no value is left out; if no block is left,
  Hardline shows the normal preview.
