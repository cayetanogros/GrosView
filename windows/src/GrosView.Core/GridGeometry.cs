namespace GrosView.Core;

public enum ViewMode { Thumbnails, Details, List }

/// <summary>Rectángulo en píxeles lógicos.</summary>
public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public bool Contains(double x, double y) => x >= X && x < Right && y >= Y && y < Bottom;
    public bool Intersects(Box other) => X < other.Right && other.X < Right && Y < other.Bottom && other.Y < Bottom;
}

/// <summary>
/// Dónde está cada elemento del contenido. Todas las celdas de una vista miden lo mismo, así que las
/// posiciones se calculan, no se miden, y valen también para celdas aún no dibujadas (marco de selección).
/// </summary>
public readonly record struct GridGeometry(int Columns, double CellWidth, double Side, double RowHeight, double OriginX, double OriginY, double Spacing)
{
    public const double Padding = 16;
    public const double DefaultSpacing = 8;
    public const double ListRowHeight = 24;
    public const double ListIconSide = 18;
    /// <summary>Ancho alrededor de la miniatura: relleno de la imagen más margen.</summary>
    public const double ThumbnailChrome = 16;
    /// <summary>Ancho además de la miniatura en Detalles: relleno, separación y columna de texto.</summary>
    public const double DetailsChrome = 16 + 10 + 200;
    public const double MinimumSize = 64;
    public const double MaximumSize = 320;
    public const double DefaultSize = 140;
    /// <summary>Ventana estrecha: la lista muestra solo Nombre, Fecha y Tamaño.</summary>
    public const double CompactListWidth = 700;

    public static double ThumbnailHeight(double side, bool tiles, bool showName) => side + 8 + (showName ? 34 : 0) + (tiles ? 12 : 0);

    public static double DetailsHeight(double side) => Math.Max(side, 96) + 16;

    /// <summary>
    /// Columnas que caben en <paramref name="width"/>. Con la cuadrícula bloqueada las celdas se estiran
    /// para que las columnas llenen el ancho exacto: crecen las miniaturas, o la columna de texto en Detalles.
    /// </summary>
    public static GridGeometry Compute(ViewMode mode, double width, double thumbnailSize, bool lockGrid, bool tiles, bool showName)
    {
        width = Math.Max(width, 0);
        if (mode == ViewMode.List)
        {
            return new GridGeometry(1, width, ListIconSide, ListRowHeight, 0, 0, 0);
        }
        var available = Math.Max(width - Padding * 2, 0);
        var chrome = mode == ViewMode.Details ? DetailsChrome : ThumbnailChrome;
        var natural = thumbnailSize + chrome;
        var columns = Math.Max(1, (int)((available + DefaultSpacing) / (natural + DefaultSpacing)));
        var cellWidth = natural;
        var side = thumbnailSize;
        if (lockGrid)
        {
            cellWidth = Math.Max((available - DefaultSpacing * (columns - 1)) / columns, 1);
            if (mode == ViewMode.Thumbnails) side = Math.Max(cellWidth - chrome, 16);
        }
        var rowHeight = mode == ViewMode.Details ? DetailsHeight(side) : ThumbnailHeight(side, tiles, showName);
        return new GridGeometry(columns, cellWidth, side, rowHeight, Padding, Padding, DefaultSpacing);
    }

    public Box Frame(int index) => new(
        OriginX + index % Columns * (CellWidth + Spacing),
        OriginY + index / Columns * (RowHeight + Spacing),
        CellWidth,
        RowHeight);

    public int? IndexAt(double x, double y, int count)
    {
        for (var i = 0; i < count; i++)
        {
            if (Frame(i).Contains(x, y)) return i;
        }
        return null;
    }

    public IEnumerable<int> Indices(Box rect, int count)
    {
        for (var i = 0; i < count; i++)
        {
            if (Frame(i).Intersects(rect)) yield return i;
        }
    }
}
