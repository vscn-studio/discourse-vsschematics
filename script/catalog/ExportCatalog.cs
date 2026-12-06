using System.IO.Compression;
using System.Text;
using Newtonsoft.Json;
using Vintagestory.API.Common;
using Vintagestory.API.Config;
using Vintagestory.API.Server;

[assembly: ModInfo("Schematic catalog exporter", "vsschematicsexport", Version = "1.0.0", Side = "Server")]

// Developer-only export from a clean vanilla server. IDs and ByType/variant properties
// have already been resolved by the game when this hook runs.
public sealed class ExportCatalog : ModSystem
{
    public override double ExecuteOrder() => 1.1;

    public override void AssetsFinalize(ICoreAPI api)
    {
        var target = Environment.GetEnvironmentVariable("VSS_CATALOG_OUTPUT");
        if (string.IsNullOrEmpty(target) || api is not ICoreServerAPI server) return;

        var rows = api.World.Blocks.Cast<CollectibleObject>().Concat(api.World.Items)
            .Where(c => c?.Code != null && !c.IsMissing && c.Id > 0)
            .OrderBy(c => c.ItemClass).ThenBy(c => c.Code.ToString(), StringComparer.Ordinal);
        using (var file = File.Create(target))
        using (var gzip = new GZipStream(file, CompressionLevel.SmallestSize))
        using (var writer = new StreamWriter(gzip, new UTF8Encoding(false)))
        {
            foreach (var c in rows)
                writer.Write(JsonConvert.SerializeObject(Describe(c)) + "\n");
        }
        server.Event.RegisterCallback(_ => server.Server.ShutDown(), 100);
    }

    private static Dictionary<string, object> Describe(CollectibleObject c)
    {
        var kind = c.ItemClass.ToString().ToLowerInvariant();
        var key = $"{c.Code.Domain}:{kind}-{c.Code.Path}";
        var row = new Dictionary<string, object>
        {
            ["code"] = c.Code.ToString(), ["id"] = c.Id, ["kind"] = kind,
            ["en"] = Lang.GetMatchingL("en", key), ["zh"] = Lang.GetMatchingL("zh-cn", key),
            ["class"] = c.Class ?? c.GetType().Name, ["stack"] = c.MaxStackSize
        };
        if (c.VariantStrict.Count > 0) row["variants"] = c.VariantStrict;
        if (c.Tool.HasValue) row["tool"] = c.Tool.Value.ToString();
        if (c.LightHsv[2] > 0) row["light"] = (int)c.LightHsv[2];
        if (c is not Block b) return row;

        row["material"] = b.BlockMaterial.ToString();
        row["draw"] = b.DrawType.ToString();
        if (b.EntityClass != null) row["entity"] = b.EntityClass;
        if (b.ForFluidsLayer) row["fluid"] = true;
        if (b.BlockBehaviors.Length > 0)
            row["behaviors"] = b.BlockBehaviors.Select(v => v.GetType().Name.Replace("BlockBehavior", "")).ToArray();
        if (b.Textures?.Count > 0)
        {
            row["textures"] = b.Textures.Where(t => t.Value?.Base != null)
                .ToDictionary(t => t.Key, t => t.Value.Base.ToString());
            var rotations = b.Textures.Where(t => t.Value?.Rotation != 0 && t.Value != null)
                .ToDictionary(t => t.Key, t => t.Value.Rotation);
            if (rotations.Count > 0) row["textureRotations"] = rotations;
        }
        if (b.Shape?.Base != null && b.Shape.Base.Path != "block/basic/cube")
        {
            row["shape"] = b.Shape.Base.ToString();
            row["rotation"] = new[] { b.Shape.rotateX, b.Shape.rotateY, b.Shape.rotateZ };
        }
        if (b.SelectionBoxes is { Length: > 0 } boxes)
        {
            var bounds = boxes.Select(v => new[] { v.X1, v.Y1, v.Z1, v.X2, v.Y2, v.Z2 }).ToArray();
            if (bounds.Length != 1 || !bounds[0].SequenceEqual(new float[] { 0, 0, 0, 1, 1, 1 }))
                row["boxes"] = bounds;
        }
        return row;
    }
}
