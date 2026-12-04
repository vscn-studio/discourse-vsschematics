# Vintage Story Blueprint Gallery

[简体中文](README.md) | **English**

Open `/schematics` on your Discourse forum to browse Vintage Story buildings shared by other players. Select a preview card, then drag to rotate the textured 3D model or zoom in for a closer look. You can also check the building’s dimensions, block count, material types, game version, and required mods, and download the complete BuildWright blueprint.

[Repository](https://github.com/vscn-studio/discourse-vsschematics) · [Report an issue](https://github.com/vscn-studio/discourse-vsschematics/issues) · [BuildWright mod page](https://mods.vintagestory.at/buildwright)

## Browsing and favorites

- Open **Blueprint gallery** in the forum sidebar and search by building name or blueprint author. Anyone with access to the forum can view a blueprint, copy its link, and download the `.vsbp` file.
- When signed in, select the bookmark on a card or detail page to save the blueprint. Select it again to remove it. You can also search within **My favorites**.
- The detail page shows both the author named in the export and the forum user who shared it. The uploader, moderators, and administrators can delete a blueprint along with its files and favorites.

## Share a blueprint from the game

1. Use a BuildWright version that supports lightweight 3D preview exports. In the blueprint library, workbench, or editor, open **Save / Export** and select **Export files (lightweight 3D preview)**.
2. Sign in to the forum, open **Blueprint gallery**, and select **Share blueprint**. Choose the entire `VintagestoryData/Buildwright/Exports/<blueprint name>/` folder. If using the individual file picker, select every file in that folder together.
3. Select **Share blueprint** to submit. Once the files pass validation, the detail page opens. Use **Copy link** to share it or **Download .vsbp** to retrieve the original blueprint.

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

Run these commands from the Discourse source root. If you already have a local checkout, put it in `plugins/discourse-vsschematics` and start with the migration. Restart Rails and the frontend development server, then visit `/schematics`.

```sh
git clone https://github.com/vscn-studio/discourse-vsschematics.git plugins/discourse-vsschematics
RAILS_ENV=development LOAD_PLUGINS=1 bundle exec rake db:migrate
```

## Site settings and backups

Search for `vsschematics` in the admin site settings.

| Setting                       | Default | Purpose                                                                   |
| ----------------------------- | ------- | ------------------------------------------------------------------------- |
| `vsschematics_enabled`        | `true`  | Enables the sidebar link, gallery pages, and file endpoints.              |
| `vsschematics_max_package_mb` | `32`    | Maximum combined size of one export in MiB. Accepts values from 1 to 128. |

If an upload returns HTTP 413, check the reverse proxy's request body limit. It must accommodate the entire export plus multipart form overhead. The forum stores blueprints, meshes, atlases, metadata, and favorites in PostgreSQL. Restoring the database backup restores the gallery.

## Development checks

From the Discourse source root, migrate the test database and run the request specs. They cover folder uploads, rejection of damaged files, original file downloads, favorites, and deletion permissions.

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vsschematics/spec/requests
```
