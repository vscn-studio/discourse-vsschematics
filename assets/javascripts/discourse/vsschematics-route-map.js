export default function () {
  this.route("schematics");
  this.route("schematic-ai", { path: "/schematics/ai" });
  this.route("schematic", { path: "/schematics/:blueprint_id" });
}
