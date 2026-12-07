# Vintage Story Blueprint Gallery

[简体中文](README.md) | **English**

Open `/schematics` on your Discourse forum to browse Vintage Story buildings shared by other players. Select a preview card, then drag to rotate the textured 3D model or zoom in for a closer look. You can also check the building’s dimensions, block count, material types, game version, and required mods, and download the complete BuildWright blueprint.

[Repository](https://github.com/vscn-studio/discourse-vsschematics) · [Report an issue](https://github.com/vscn-studio/discourse-vsschematics/issues) · [BuildWright mod page](https://mods.vintagestory.at/buildwright)

## Browsing and favorites

- Open **Blueprint gallery** in the forum sidebar and search by building name or blueprint author. Anyone with access to the forum can view a blueprint, copy its link, and download the `.vsbp` file.
- When signed in, select the bookmark on a card or detail page to save the blueprint. Select it again to remove it. You can also search within **My favorites**.
- The detail page shows the blueprint author and the forum user who shared it. Uploaders can select **Edit blueprint details** or delete their own blueprints. Moderators and administrators can edit or delete any blueprint. Deletion also removes its files and favorites.

## AI Builder

1. Open **AI Builder** to the right of **My favorites** at `/schematics/ai`. Sign in and select the target game version. The plugin ships vanilla registry snapshots for stable 1.22.0 through 1.22.7 and 1.23.0-pre.1 through pre.3. The model can look up block and item IDs, English and Chinese names, variants, materials, behaviors, and stack sizes for the selected version.
2. Use the community model or enter a public OpenAI-compatible HTTPS endpoint reachable from the forum, a model ID, and any required API key. Both a base URL ending in `/v1` and a full `/chat/completions` URL are supported. The forum sends the design request, conversation, and relevant registry data to the selected service. The custom API key is used for requests from the current page session.
3. Ask for a 7 × 9 oak cabin with a south-facing door. Follow up with changes such as a chiseled granite windowsill or a chest containing three sticks. Each member receives three starting credits once by default. Credits carry over indefinitely and both model options use the same balance. Each generation or revision reserves one credit, consumes it on success and releases it on failure or timeout. Enter a code from an administrator under **Credit code** and click **Redeem code** to top up.
   Sidekiq processes the generation in the background. You can leave and reopen AI Builder to check progress and download the result. A replacement worker can resume a pending request after a restart. Replaying the same request only counts once.
   Choose Simple, Balanced or Detailed under **Building detail**. The status shows when the model starts sending a response, uses a material lookup or corrects a validation error. The model can return just the changed operations for a revision. The saved draft always contains the complete validated design.
4. Select the local Vintage Story installation or its `assets` directory. The browser reads shapes and PNG textures on the device. Browsers with persistent directory handles can reconnect to the previous folder. With the directory-input fallback, choose the folder again when reopening the page. Missing textures use material colors, and dynamic shapes may use their selection boxes.
5. Inspect the preview and download the `.vsbp` to open in BuildWright. Files preserve fluid layers, face decorations, ordinary chest inventories, and 16³ chisel cuboids. Only the author can access a draft or download it. To share the result, open it in the game and use the gallery export workflow below.
   The download is available as soon as the draft is saved. Geometry loads separately and can be retried with **Reload preview**. If the browser cannot draw the 3D view, it shows a top view with lighter colors for higher blocks.

## Share a blueprint from the game

1. Use a BuildWright version that supports lightweight 3D preview exports. In the blueprint library, workbench, or editor, open **Save / Export** and select **Export files (lightweight 3D preview)**.
2. Sign in to the forum, open **Blueprint gallery**, and select **Share blueprint**. Choose the entire `VintagestoryData/Buildwright/Exports/<blueprint name>/` folder. If using the individual file picker, select every file in that folder together.
3. Review the blueprint name, author, and description from the export in the upload window. Edit them as needed, then select **Share blueprint**. Once the files pass validation, the detail page opens. Use **Copy link** to share it or **Download .vsbp** to retrieve the original blueprint.

| Export file             | Purpose                                                                                                                    |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `<blueprint name>.vsbp` | The complete blueprint archive. Downloads preserve the original bytes, including groups, block entities, and chisel data.  |
| `preview.json`          | The export manifest with blueprint metadata, game version, required mods, texture atlas list, and the SHA-256 of the mesh. |
| `preview.mesh`          | The BWPM v1 mesh the browser renders on cards and detail pages.                                                            |
| `atlas-*.png`           | The texture atlases used by the mesh. Repeated regions share one copy, and the PNGs preserve transparency.                 |

If an atlas is missing or the mesh checksum fails, select the complete folder from a single export. The forum publishes the blueprint after the whole package passes validation.

## Installation

The forum requires Discourse `2026.5.0` or later. Viewing 3D previews requires a browser with WebGL support. The plugin bundles Three.js, and the forum serves the preview scripts and textures. [Three.js MIT license](public/vendor/LICENSE)

### Docker deployment

In the deployment directory, add the clone command to the existing `hooks.after_code` list in `containers/app.yml`.

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-vsschematics.git
```

Rebuild the container from the deployment directory to install the plugin and run its database migration. These commands use the standard path and container name. Rebuild again to install updates.

```sh
cd /var/discourse
./launcher rebuild app
```

### Local development

Run these commands from the Discourse source root. If you already have a local checkout, put it in `plugins/discourse-vsschematics` and start with the migration. Restart Rails, Sidekiq and the frontend development server, then visit `/schematics`.

```sh
git clone https://github.com/vscn-studio/discourse-vsschematics.git plugins/discourse-vsschematics
RAILS_ENV=development LOAD_PLUGINS=1 bundle exec rake db:migrate
```

## Site settings and backups

Open **Vintage Story Blueprint Gallery → Credit codes** in the admin plugin list (`/admin/plugins/discourse-vsschematics/credit-codes`). Enter one case-sensitive code per line, set the credits per code for the batch (default 1) and click **Add codes**. Each code can be redeemed once across the site. Duplicate entries retain their original value and redemption status. The history lists each used code, member, credits and redemption time, most recent first.

The plugin setting `vsschematics_ai_initial_credits` controls the one-time grant for new credit accounts. Requests submitted before the upgrade use the old allowance and existing blueprints have no retroactive cost. Run the migration and restart Rails and Sidekiq when updating. The `vsschematics_enabled` switch controls the sidebar link, gallery, AI Builder and file endpoints. To offer a community model, enable Discourse AI and configure its default text model, or set `vsschematics_ai_model_id` to an existing model’s numeric ID. A value of 0 follows the Discourse AI default. The custom endpoint option also works independently.

| AI Builder setting | Default | Effect |
| --- | --- | --- |
| `vsschematics_ai_request_timeout_seconds` | 360 seconds | Total time per model call, from 15 to 900 seconds. The upstream gateway may time out earlier. |
| `vsschematics_ai_streaming` | On | Receive the response incrementally. If a custom endpoint explicitly rejects streaming, the plugin requests ordinary JSON within the same deadline. |
| `vsschematics_ai_max_output_tokens` | 4096 | Output budget per call, from 512 to 16384 tokens. Community models also respect their own output limit. |
| `vsschematics_ai_lookup_rounds` | 1 | Additional material lookup rounds, from 0 to 2. Set to 0 to use the initial palette only. |
| `vsschematics_ai_repair_attempts` | 1 | Automatic retries per generation, from 0 to 2. The model can continue from the last complete placement or correct a validation error. |
| `vsschematics_ai_default_detail` | `balanced` | Initial detail for new designs. Choices are `simple`, `balanced` and `detailed`. |

AI Builder normalizes material code casing, missing `game:` prefixes and reversed cuboid corners. When the model corrects a blueprint, it receives candidate materials from the selected game version. If validation still fails, AI Builder keeps the description and displays the reason.

Lookups and repairs may add model calls and provider costs. Each successfully saved blueprint consumes one credit.

If an upload returns HTTP 413, check the reverse proxy's request body limit. It must accommodate the entire export plus multipart form overhead. The forum stores blueprints, meshes, atlases, metadata, and favorites in PostgreSQL. Restoring the database backup restores the gallery.

AI Builder uses a dedicated Sidekiq queue, `vsschematics_ai`. Each Sidekiq process listening to `default` adds one independent thread for this queue, so ordinary forum jobs can accumulate while a blueprint starts. To process more blueprints concurrently, set `VSSCHEMATICS_AI_CONCURRENCY` in the worker environment and restart Sidekiq. Allow one database connection per concurrent generation. Set the value to `0` to turn off the automatic thread on a process. Processes explicitly configured to consume `vsschematics_ai` use their existing queue configuration.

Update both web and Sidekiq processes when upgrading. After restart, check the process list at `/sidekiq` for a worker listening to `vsschematics_ai`. The upgrade picks up still-valid requests from the old queue, including custom-model requests. The page shows time since submission and distinguishes a backlog, an offline worker, a pause and a model call in progress. A request that waits 30 minutes without being claimed releases its reserved credit and can be resubmitted with the saved description.

## Development checks

To regenerate a patch's metadata from a clean vanilla installation, run `./script/catalog/export.ps1 -GameDir 'path/to/game'` from the plugin directory. The exporter uses .NET 10 and a temporary server data directory and writes the registry into `data/catalog`. Forum installations read the bundled snapshots directly.

From the Discourse source root, migrate the test database and run the plugin specs. They cover gallery uploads, file validation, favorites, ownership, versioned registries, AI generation, private downloads, permanent credits and code redemption.

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vsschematics/spec
```
