namespace GrosView.Core;

public enum SidebarSection { Favorites, Places }

/// <summary>
/// Identidad de una fila del sidebar. Una carpeta puede salir varias veces (como favorito y dentro
/// del árbol de otro favorito), así que una fila es su carpeta más la fila raíz de la que cuelga.
/// </summary>
public sealed record SidebarRowId(SidebarSection Section, string Root, string Path)
{
    /// <summary>
    /// Fila que se resalta cuando la carpeta cambia desde fuera del sidebar: la actual si ya es esa
    /// carpeta; si no, el propio favorito; si no, su fila en el árbol actual; si no, la del primer
    /// favorito o de la ubicación más específica que la contiene.
    /// </summary>
    public static SidebarRowId? Row(string path, SidebarRowId? current, IReadOnlyList<string> favorites, IReadOnlyList<string> places)
    {
        if (current != null && AppPaths.SamePath(current.Path, path)) return current;
        if (favorites.FirstOrDefault(f => AppPaths.SamePath(f, path)) is string favorite)
        {
            return new SidebarRowId(SidebarSection.Favorites, favorite, path);
        }

        bool Contains(string root)
        {
            if (AppPaths.SamePath(root, path)) return true;
            var prefix = root.EndsWith('\\') ? root : root + "\\";
            return path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
        }

        if (current != null && Contains(current.Root)) return current with { Path = path };
        if (favorites.FirstOrDefault(Contains) is string favoriteRoot)
        {
            return new SidebarRowId(SidebarSection.Favorites, favoriteRoot, path);
        }
        if (places.Where(Contains).MaxBy(p => p.Length) is string place)
        {
            return new SidebarRowId(SidebarSection.Places, place, path);
        }
        return null;
    }
}
