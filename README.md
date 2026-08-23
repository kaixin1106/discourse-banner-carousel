# discourse-banner-carousel

`discourse-banner-carousel` adds scheduled, route-aware site banners to
Discourse. It is maintained by MeowPy and remains independent of the MeowPy
theme: it does not modify the theme's sidebar, three-column grid, welcome
banner, list controls, search controls, or `#main-outlet-wrapper`.

## Compatibility and placement

The plugin requires Discourse `2026.8.0-latest.1` or newer. In that version, the
verified `below-site-header` plugin outlet is always rendered before
`#main-outlet-wrapper`. It follows the optional core welcome banner only when
that banner uses the `below_site_header` position; a welcome banner using
`above_topic_content` is rendered later inside the main wrapper. The carousel
therefore sits outside the sidebar/content grid, and its application-level
component survives Ember route transitions. The rendered banner starts
immediately below the site header, stays centered at the same overall width as
`#main-outlet-wrapper`, and remains responsive without adding horizontal
overflow.

The common stylesheet uses only `dbc-` selectors. It reads the MeowPy theme
color tokens `--meowpy-surface`, `--meowpy-text`, `--meowpy-border`, and
`--meowpy-brand`, plus the layout tokens `--meowpy-sidebar-width`,
`--meowpy-content-width`, `--meowpy-layout-gap`, and `--meowpy-column-gap`.
Native Discourse fallbacks keep the plugin usable without the MeowPy theme.

Control markers share one thickness token: `--dbc-marker-thickness` sizes the
unselected dots, the paused active line, and the autoplay progress capsule
together (0.55rem on the strip below the banner, 0.45rem on the overlaid
glass pill). A theme overrides that single variable to resize all of them at
once; the progress capsule can never drift taller than the dots.

## Local development installation

For a non-containerized Discourse checkout, link the plugin into the checkout
and migrate both databases:

```bash
cd /path/to/discourse/plugins
ln -s /path/to/discourse-banner-carousel discourse-banner-carousel
cd ..
bin/rails db:migrate
RAILS_ENV=test bin/rails db:migrate
```

When Discourse runs in Docker and only the Discourse checkout is mounted into
the container, an absolute link to a sibling host directory will be broken in
the container. Copy the plugin into the mounted checkout instead. For this
workspace, from the plugin source directory:

```bash
mkdir -p ../discourse/plugins/discourse-banner-carousel
rsync -a ./ ../discourse/plugins/discourse-banner-carousel/
docker exec -u discourse:discourse -w /src discourse_dev bin/rails db:migrate
docker exec -u discourse:discourse -w /src discourse_dev \
  env RAILS_ENV=test bin/rails db:migrate
```

If the Ember development builder was already running when the plugin was first
added, restart only `node bin/dev --only ember` once. After it reports a
successful build, hard-refresh the browser so its import map uses the new
digested plugin bundle. Routine Ruby or stylesheet changes do not require a
container rebuild in development.

## Production installation

Add the plugin repository to the `after_code` hook in
`/var/discourse/containers/app.yml`. Replace `<repository-url>` with the real
Git repository URL:

```yaml
hooks:
  after_code:
    - exec:
        cd: /var/www/discourse/plugins
        cmd:
          - git clone <repository-url> discourse-banner-carousel
```

Then rebuild the container:

```bash
cd /var/discourse
./launcher rebuild app
```

Discourse applies the plugin migration during the rebuild. Open
**Admin -> Plugins -> Banner carousel** to manage banners.

The direct administration URL is:

```text
/admin/plugins/discourse-banner-carousel/banners
```

## Usage

Each banner has an optional title, optional subtitle and target URL, desktop and
mobile images, alternative text, page range, theme selection, enabled state,
order, and optional publish/unpublish times. A regular banner requires a desktop
image, so the simplest valid banner is one image with no title or subtitle.
Uploads take precedence over their corresponding URL fields; deleting an upload
restores the saved URL fallback.

Page ranges are `All pages`, `Home page`, `Topic list pages` (such as Latest
and Top), `Category pages`, and `Individual topic pages` (`/t/...`). An enabled
banner becomes visible when its start time is reached and stops being visible
at its end time. Empty start or end values make that side of the schedule
open-ended. Times entered in the browser are saved as UTC and displayed again
in the administrator's local time.

The **Themes** picker restricts a banner to one or more interface themes. It is
a multi-select: pick any combination of themes and remove entries again from
the header chips. Leaving it empty keeps the classic behavior — the banner shows
under every theme. When themes are selected, visitors only see the banner while
that theme is their active interface theme (the default theme for anonymous
visitors, or the theme chosen in their preferences). The active theme is read
from core's `discourse_theme_id` meta tag on each page load, so switching a
user's theme takes effect immediately without any extra banner request.

Enable `Use blank image placeholder` to create a text-only banner without an
image. When no banner is active for the current route, the plugin renders no
visible carousel or empty spacing.

### Banner preloading during boot

While the forum is loading, the plugin fetches the list of every active banner
and warms the browser cache — but only for images that can actually be shown:
banners scoped to the entry route (guessed from the URL, refined by the
carousel once the router settles) and the device's `<picture>` variant, so a
desktop visitor no longer downloads mobile images. Only the first visible
slide (high priority) and the next slide are warmed during boot; autoplay
always advances to a warmed slide, so transitions stay instant without ever
downloading the whole deck. Anything further is warmed lazily — when rotation
reaches it, or on hover of its navigation dot — and then stays cached for the
session. Users whose browser asks to save data (`Save-Data`) get no
speculative warm-up at all. This preload is deliberately **non-blocking**: it
never delays the first paint or keeps the native splash screen visible, and
the carousel's first render only waits a bounded window (2 s) for the
preloaded list before falling back to its own request. A failed preload
request fails open.

The carousel always works on the full active list and scopes it locally, so
navigating between pages never triggers another banner request. Live changes
are pushed to open tabs over MessageBus
(`/discourse-banner-carousel/changed`); a 5-minute fallback poll covers missed
messages. Responses carry a short `max-age`, so open tabs usually serve the
payload from local memory without any request at all; a MessageBus nudge
revalidates with a cache-busting parameter to punch through it.

### Automatic image variants

Uploaded banner images do not have to be pre-sized: upload one high-resolution
asset and the plugin generates 960 px and 1920 px wide variants through
Discourse's image pipeline (`OptimizedImage`). The serializer exposes them as
`image_srcset` / `mobile_image_srcset` width descriptors plus a `sizes`
declaration of the carousel's real layout width, so each visitor's browser
downloads only the smallest variant that covers its viewport and pixel density
— and decodes a small bitmap instead of a huge one, which keeps slide
transitions smooth on phones. The original file is never served to visitors;
explicit mobile uploads still take precedence over the automatic variants,
external image URLs pass through untouched, narrower originals are never
upscaled, and a failed resize simply falls back to the original URL.

Open **Admin -> Plugins -> Banner carousel -> Settings** to configure motion.
`Animation mode` provides five options: `Overlay` moves the incoming image over
the stationary old image, `Slide` moves both images together in the same
direction, `Fade` dissolves the incoming image in over the stationary one,
`Zoom fade` dissolves it in with a slight enlargement for a cinematic feel, and
`None` switches instantly. `Animation easing` provides Gentle, Smooth, Snappy,
Expo (aggressive deceleration), Back (slight overshoot), and Linear speed
curves, and `Animation duration` controls how long the transition takes
(150–1500 ms, default 420 ms). In the animated modes the old image remains
rendered until the incoming image has fully arrived.

`Copy style` controls how titles and subtitles are presented: `Solid bar`
shows them on a strip below the image, while `Gradient scrim` blends them into
a gradient over the image itself. `Copy position` places them at the bottom
left (default), centered, or bottom center. `Ken Burns effect` slowly zooms
banner images while they are shown for a subtle cinematic feel.

`Controls position` decides where the carousel controls live. `Overlaid on the
image` (default) floats them on the banner as a frosted dark pill in the
bottom-right corner — arrows stay hidden until the visitor hovers or focuses
the carousel, and narrow touch screens drop the arrows entirely in favor of
swiping. `Strip below the banner` keeps the classic row underneath.
`Parallax depth` lets the slide image lag behind its travelling layer during
overlay and slide transitions so foreground and background move at different
speeds, and `Parallax strength` tunes that lag (5–40% of the layer width,
default 22%); the image is overscanned by the same amount, so its frame is
never revealed. `Edge shadow` casts a soft directional shadow from the
travelling banner onto the one beneath it, including while a swipe gesture is
in progress, which makes the moving banner read as a lifted layer. Parallax
and the shadow apply only to the horizontal modes; fade and zoom keep their
own motion language.

`Autoplay interval` accepts a number of seconds (minimum 1, default 5) and
controls how long each banner stays on screen before the carousel
automatically switches to the next one; while autoplay runs, the active dot is
replaced by a capsule-shaped progress bar as tall as the dot itself, whose
white fill sweeps across over one interval and resets on every slide change.
The handoff between dot and progress bar is instant and restarts cleanly on
every resume, so interrupting autoplay with a touch swipe never leaves a stale
dot next to the bar. Autoplay keeps running while visitors hover,
focus, or click anywhere in the carousel — only the pause button (remembered
across page loads on the same device) stops it. Visitors can swipe
horizontally on touch devices to change banners: the current banner and its
neighbour travel together under the finger like a film strip, a quick flick
commits even when the travel distance is short, and lifting the finger eases
both banners to their resting position on a plain smooth ease-out — never an
overshooting curve, whatever the transition easing is set to — with a glide
proportional to the remaining distance and trimmed by the release speed so a
flick lands with the finger's momentum. The travelling banner casts a soft
directional shadow towards its target while it moves, before the slide swap
lands — no snapping or hard cuts. A drag also suppresses the tap that would
otherwise
open the banner link underneath the finger. The carousel pauses both rotation
and background polling while the tab is hidden. Animation, autoplay progress,
and the Ken Burns effect are disabled when the user prefers reduced motion.

## Upgrade

Keep the same `app.yml` hook, update the desired repository revision if it is
pinned, back up the database, and rebuild:

```bash
cd /var/discourse
./launcher rebuild app
```

Discourse clones the configured revision into the new container and applies
new migrations once.

For this local Docker workspace, copy the updated source over the installed
directory again and run the development migration:

```bash
rsync -a ./ ../discourse/plugins/discourse-banner-carousel/
docker exec -u discourse:discourse -w /src discourse_dev bin/rails db:migrate
```

Restart the Ember development builder only when newly added or removed
frontend entrypoints are not picked up automatically, then hard-refresh the
browser.

## Uninstallation

Removing plugin code does not automatically delete banner data. For a normal
uninstall, remove the plugin's `git clone` line from `app.yml` and rebuild the
container. The `banner_carousel_banners` table remains available for a later
reinstall.

To permanently remove the data, first back up the database. While the plugin
is still installed, enter the container and run its reversible down migration:

```bash
cd /var/discourse
./launcher enter app
RAILS_ENV=production bundle exec rake "plugin:migrate:down[discourse-banner-carousel]"
exit
```

Then remove the hook and rebuild. The down migration deletes this plugin's
polymorphic upload references before dropping its table.

For a local development uninstall, stop the development processes, remove the
exact `discourse/plugins/discourse-banner-carousel` directory or link, and
start Discourse again. Leave the table in place for a reversible uninstall, or
run the same `plugin:migrate:down` task with `RAILS_ENV=development` before
removing the code when the local banner data should also be deleted.

## Routes and API

The public, read-only endpoint is:

```text
GET /banner-carousel/banners.json?route=<scope>
```

The frontend sends one of `home`, `discovery`, `category`, `topic`, or `all`.
The endpoint also understands corresponding Discourse route names. Category
scope is public page targeting, not a category authorization boundary; banners
must not contain private category information. Requests without a route return
only banners configured for all pages and all themes.

Every serialized banner carries a `theme_ids` array; an empty list means every
theme, a non-empty list is resolved against the active interface theme on the
client (the same way route scoping works), so the server-side payload stays
shareable between visitors using different themes.

`GET /banner-carousel/banners.json?preload=1` returns the full active list for
every scope; this is what the boot preload and the carousel itself consume, so
route switching happens client-side without further requests.

The payload is cached server-side for 5 minutes and swept whenever a banner is
written (create, update, destroy, reorder, or upload detachment). Responses
carry an ETag, a `digest` field and `Cache-Control: private, max-age=120`:
within that window open tabs serve the payload from local memory, later polls
revalidate to an empty `304`, and MessageBus clients compare the pushed digest
against the rendered one before refetching (busting the browser cache with a
timestamp parameter when a change is signaled).

Administrator endpoints are:

```text
GET    /admin/plugins/discourse-banner-carousel/banners.json
POST   /admin/plugins/discourse-banner-carousel/banners.json
GET    /admin/plugins/discourse-banner-carousel/banners/:id.json
PUT    /admin/plugins/discourse-banner-carousel/banners/:id.json
DELETE /admin/plugins/discourse-banner-carousel/banners/:id.json
PUT    /admin/plugins/discourse-banner-carousel/banners/reorder.json
```

Desktop and mobile images can use either configured URLs or Discourse Upload
records. Uploaded images take precedence over URL fallbacks, are retained with
`UploadReference`, and are cooked through Discourse's URL helper. Upload-backed
banners additionally expose `image_srcset` / `mobile_image_srcset` (see
"Automatic image variants"); both fields are `null` when no variants apply.
Because the banner endpoint is public, secure uploads are rejected and are
also filtered if an existing upload later becomes secure.

## Local validation

With this directory present as `plugins/discourse-banner-carousel` in a
Discourse development checkout, run:

```bash
bin/rails db:migrate
RAILS_ENV=test bin/rails db:migrate
bin/rake "plugin:spec[discourse-banner-carousel]"
bin/rake "plugin:qunit[discourse-banner-carousel]"
LOAD_PLUGINS=1 bin/rspec \
  plugins/discourse-banner-carousel/spec/system/banner_carousel_spec.rb
```

The final command uses Discourse's Playwright system-test driver at desktop and
mobile viewports. The JavaScript acceptance suite separately verifies that SPA
route transitions retain exactly one carousel outside `#main-outlet-wrapper`.
Migrations, RSpec, QUnit, and browser verification require loading the plugin
from a Discourse checkout.
