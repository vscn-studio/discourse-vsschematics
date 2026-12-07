import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { modifier } from "ember-modifier";
import getURL from "discourse/lib/get-url";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import drawHeightMap from "../lib/schematic-height-map";

let cardQueue = Promise.resolve();

export default class SchematicPreview extends Component {
  @tracked state = "loading";
  @tracked missingTextures = 0;
  view;
  pointer;

  mount = modifier((canvas, [blueprint, interactive, draft, assets]) => {
    const controller = new AbortController();
    const { signal } = controller;
    let resize;
    this.state = "loading";
    this.missingTextures = 0;
    const load = async () => {
      try {
        signal.throwIfAborted();
        const base = "/plugins/discourse-vsschematics/preview/";
        let view;
        if (draft) {
          const url = getURL(base + "local-building.js");
          const { createLocalPreview } = await import(
            /* webpackIgnore: true */ url
          );
          view = await createLocalPreview(
            canvas,
            draft.preview,
            assets,
            signal
          );
        } else {
          const url = getURL(base + "viewer.js");
          const { createPreview } = await import(/* webpackIgnore: true */ url);
          view = await createPreview(
            canvas,
            getURL("/schematics/" + blueprint.id + "/assets/"),
            blueprint.manifest,
            signal
          );
        }
        if (signal.aborted || !interactive) {
          view.dispose();
        } else {
          this.view = view;
          resize = new ResizeObserver(() => view.draw());
          resize.observe(canvas);
        }
        if (!signal.aborted) {
          this.missingTextures = view.missingTextures || 0;
          this.state = "ready";
        }
      } catch (error) {
        if (!signal.aborted) {
          this.state =
            draft && drawHeightMap(canvas, draft.preview)
              ? "height-map"
              : "failed";
        }
      }
    };
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) {
          observer.disconnect();
          if (interactive) {
            load();
          } else {
            cardQueue = cardQueue.then(load);
          }
        }
      },
      { rootMargin: "100px" }
    );
    observer.observe(canvas);
    return () => {
      controller.abort();
      observer.disconnect();
      resize?.disconnect();
      this.view?.dispose();
      this.view = null;
      this.pointer = null;
    };
  });

  @action down(event) {
    if (!this.view || event.button !== 0 || !event.isPrimary) {
      return;
    }
    event.currentTarget.setPointerCapture(event.pointerId);
    this.pointer = { id: event.pointerId, x: event.clientX, y: event.clientY };
  }

  @action move(event) {
    if (this.pointer?.id === event.pointerId) {
      this.view?.rotate(
        (this.pointer.x - event.clientX) * 0.012,
        (event.clientY - this.pointer.y) * 0.012
      );
      this.pointer.x = event.clientX;
      this.pointer.y = event.clientY;
    }
  }

  @action up(event) {
    if (this.pointer?.id === event.pointerId) {
      this.pointer = null;
    }
  }

  @action wheel(event) {
    if (this.view) {
      event.preventDefault();
      this.zoom(event.deltaY < 0 ? 1.12 : 1 / 1.12);
    }
  }

  @action rotate(direction) {
    this.view?.rotate((direction * Math.PI) / 8, 0);
  }

  @action zoom(factor) {
    this.view?.zoomBy(factor);
  }

  @action reset() {
    this.view?.reset();
  }

  get ready() {
    return this.state === "ready";
  }
  get failed() {
    return this.state === "failed";
  }
  get heightMap() {
    return this.state === "height-map";
  }

  <template>
    <div
      class="vss-preview
        {{if @interactive 'vss-preview--interactive'}}
        {{if this.heightMap 'vss-preview--map'}}"
    >
      {{#if @interactive}}
        <canvas
          aria-label={{if @draft @draft.name @blueprint.manifest.name}}
          role="img"
          {{this.mount @blueprint true @draft @assets}}
          {{on "pointerdown" this.down}}
          {{on "pointermove" this.move}}
          {{on "lostpointercapture" this.up}}
          {{on "wheel" this.wheel passive=false}}
        ></canvas>
      {{else}}
        <canvas
          role="img"
          aria-label={{@blueprint.manifest.name}}
          {{this.mount @blueprint false}}
        ></canvas>
      {{/if}}
      {{#if this.heightMap}}
        <span class="vss-map-caption">{{i18n
            "vsschematics.ai.height_map"
          }}</span>
      {{else}}{{#unless this.ready}}
          <span class="vss-preview-status" role="status">{{dIcon "cube"}}
            {{#if this.failed}}{{i18n
                (if
                  @draft
                  "vsschematics.ai.preview_failed"
                  "vsschematics.preview_failed"
                )
              }}{{else}}{{i18n "vsschematics.preview_loading"}}{{/if}}
          </span>
        {{/unless}}{{/if}}
      {{#if @interactive}}
        {{#if this.ready}}
          <div
            class="vss-view-tools"
            role="group"
            aria-label={{i18n "vsschematics.view_controls"}}
          >
            <DButton
              @icon="rotate-left"
              @title="vsschematics.turn_left"
              @action={{fn this.rotate -1}}
            />
            <DButton
              @icon="rotate-right"
              @title="vsschematics.turn_right"
              @action={{fn this.rotate 1}}
            />
            <DButton
              @icon="minus"
              @title="vsschematics.zoom_out"
              @action={{fn this.zoom 0.8}}
            />
            <DButton
              @icon="plus"
              @title="vsschematics.zoom_in"
              @action={{fn this.zoom 1.25}}
            />
            <DButton
              @icon="expand"
              @title="vsschematics.reset"
              @action={{this.reset}}
            />
          </div>
        {{/if}}
      {{/if}}
    </div>
    {{#if this.missingTextures}}
      <p class="vss-muted" role="status">{{i18n
          "vsschematics.ai.missing_textures"
          count=this.missingTextures
        }}</p>
    {{/if}}
  </template>
}
