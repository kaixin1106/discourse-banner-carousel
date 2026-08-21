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
mobile images, alternative text, page range, enabled state, order, and optional
publish/unpublish times. A regular banner requires a desktop image, so the
simplest valid banner is one image with no title or subtitle. Uploads take
precedence over their corresponding URL fields; deleting an upload restores the
saved URL fallback.

Page ranges are `All pages`, `Home page`, `Topic list pages` (such as Latest
and Top), `Category pages`, and `Individual topic pages` (`/t/...`). An enabled
banner becomes visible when its start time is reached and stops being visible
at its end time. Empty start or end values make that side of the schedule
open-ended. Times entered in the browser are saved as UTC and displayed again
in the administrator's local time.

Enable `Use blank image placeholder` to create a text-only banner without an
image. When no banner is active for the current route, the plugin renders no
visible carousel or empty spacing.

### Banner preloading during boot

While the forum is loading, the plugin fetches the list of every active banner
and warms the browser cache — but only for images that can actually be shown:
banners scoped to the entry route (guessed from the URL, refined by the
carousel once the router settles) and the device's `<picture>` variant, so a
desktop visitor no longer downloads mobile images. The first visible slide is
fetched at high priority; remaining slides warm one at a time while the
browser is idle, so they never compete with critical boot resources. This
preload is deliberately **non-blocking**: it never delays the first paint or
keeps the native splash screen visible, and the carousel's first render only
waits a bounded window (2 s) for the preloaded list before falling back to its
own request. A failed preload request fails open.

The carousel always works on the full active list and scopes it locally, so
navigating between pages never triggers another banner request. Live changes
are pushed to open tabs over MessageBus
(`/discourse-banner-carousel/changed`); a 5-minute fallback poll covers missed
messages, and every poll revalidates against the endpoint's ETag, so an
unchanged payload costs an empty `304` instead of a full rebuild.

Open **Admin -> Plugins -> Banner carousel -> Settings** to configure motion.
`Animation mode` provides four options: `Overlay` moves the incoming image over
the stationary old image, `Slide` moves both images together in the same
direction, `Fade` dissolves the incoming image in over the stationary one, and
`None` switches instantly. `Animation easing` provides Gentle, Smooth, Snappy,
and Linear speed curves, and `Animation duration` controls how long the
transition takes (150–1500 ms, default 420 ms). In the animated modes the old
image remains rendered until the incoming image has fully arrived.

`Copy style` controls how titles and subtitles are presented: `Solid bar`
shows them on a strip below the image, while `Gradient scrim` blends them into
a gradient over the image itself. `Copy position` places them at the bottom
left (default), centered, or bottom center. `Ken Burns effect` slowly zooms
banner images while they are shown for a subtle cinematic feel.

`Autoplay interval` accepts a number of seconds (minimum 1, default 5) and
controls how long each banner stays on screen before the carousel
automatically switches to the next one; while autoplay runs, the active dot is
replaced by a short rounded line that fills up as the autoplay progress and
resets on every slide change. Autoplay keeps running while visitors hover,
focus, or click anywhere in the carousel — only the pause button (remembered
across page loads on the same device) stops it. Visitors can swipe
horizontally on touch devices to change banners, and the carousel pauses both
rotation and background polling while the tab is hidden. Animation, autoplay
progress, and the Ken Burns effect are disabled when the user prefers reduced
motion.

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
only banners configured for all pages.

`GET /banner-carousel/banners.json?preload=1` returns the full active list for
every scope; this is what the boot preload and the carousel itself consume, so
route switching happens client-side without further requests.

The payload is cached server-side for 60 seconds and swept whenever a banner is
written (create, update, destroy, reorder, or upload detachment). Responses
carry an ETag plus a `digest` field: unchanged polls revalidate to an empty
`304`, and MessageBus clients compare the pushed digest against the rendered
one before refetching.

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
`UploadReference`, and are cooked through Discourse's URL helper. Because the
banner endpoint is public, secure uploads are rejected and are also filtered
if an existing upload later becomes secure.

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
