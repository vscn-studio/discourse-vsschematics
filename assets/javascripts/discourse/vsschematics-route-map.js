export default function () {
  this.route("schematics");
  this.route("schematic", { path: "/schematics/:blueprint_id" });
}
