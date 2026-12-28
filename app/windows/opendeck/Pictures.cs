// Draws the buttons and icons. The measures are for a picture of 144x144.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;

static class Pictures {
    const int Size = 144;
    static readonly Color Accent = Color.FromArgb(45, 212, 191), Front = Color.FromArgb(240, 240, 240), Dim = Color.FromArgb(120, 120, 128), Live = Color.FromArgb(224, 49, 49);

    /// The picture for a button as an address with the data inside.
    public static string Button(string action, AppState app) {
        // While it is shared, the button of the other kind would end the sharing too, so it stays as it is.
        var connects = app.State == 2;
        var live = action == "screen" ? app.State == 3 : action == "camera" && app.State == 4;
        var off = app.State < 0 || app.State == 0 && action != "online";
        using (var bitmap = new Bitmap(Size, Size, PixelFormat.Format32bppArgb)) {
            using (var g = Prepare(bitmap)) {
                g.Clear(live ? Live : Color.Black);
                var front = off ? Dim : Front;
                Symbol(g, action, front, live ? Front : off ? Dim : Accent);
                if (action == "online") {
                    Label(g, app.State < 0 ? "SATR" : "Online " + app.Online, front);
                    if (app.Live > 0) Count(g, app.Live);
                } else {
                    Label(g, live ? "Na żywo" : connects ? "Łączę…" : action == "screen" ? "Ekran" : "Kamera", front);
                }
            }
            using (var stream = new MemoryStream()) {
                bitmap.Save(stream, ImageFormat.Png);
                return "data:image/png;base64," + Convert.ToBase64String(stream.ToArray());
            }
        }
    }

    public static void SaveIcons(string folder) {
        Directory.CreateDirectory(folder);
        foreach (var action in new[] { "screen", "camera", "online" }) SaveIcon(folder, action, 72, g => { g.Clear(Color.Black); g.TranslateTransform(0, 18); Symbol(g, action, Front, Accent); });
        SaveIcon(folder, "plugin", 72, g => { g.Clear(Color.Black); Logo(g, Front); });
        SaveIcon(folder, "category", 28, g => Logo(g, Front));
    }

    /// OpenDeck takes the larger one on sharp screens.
    static void SaveIcon(string folder, string name, int size, Action<Graphics> draw) {
        foreach (var scale in new[] { 1, 2 }) {
            using (var bitmap = new Bitmap(size * scale, size * scale, PixelFormat.Format32bppArgb)) {
                using (var g = Prepare(bitmap)) draw(g);
                bitmap.Save(Path.Combine(folder, name + (scale == 2 ? "@2x" : "") + ".png"), ImageFormat.Png);
            }
        }
    }

    static Graphics Prepare(Bitmap bitmap) {
        var g = Graphics.FromImage(bitmap);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.TextRenderingHint = TextRenderingHint.AntiAlias;
        g.ScaleTransform(bitmap.Width / (float)Size, bitmap.Height / (float)Size);
        return g;
    }

    static GraphicsPath Rounded(float x, float y, float width, float height, float radius) {
        var path = new GraphicsPath();
        path.AddArc(x, y, radius * 2, radius * 2, 180, 90);
        path.AddArc(x + width - radius * 2, y, radius * 2, radius * 2, 270, 90);
        path.AddArc(x + width - radius * 2, y + height - radius * 2, radius * 2, radius * 2, 0, 90);
        path.AddArc(x, y + height - radius * 2, radius * 2, radius * 2, 90, 90);
        path.CloseFigure();
        return path;
    }

    static Pen Line(Color color) {
        return new Pen(color, 7) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
    }

    static void Symbol(Graphics g, string action, Color front, Color accent) {
        using (var line = Line(front))
        using (var other = Line(accent)) {
            if (action == "screen") {
                using (var screen = Rounded(34, 22, 76, 50, 8)) g.DrawPath(line, screen);
                g.DrawLine(line, 56, 88, 88, 88);
                g.DrawLine(other, 72, 60, 72, 38);
                g.DrawLines(other, new[] { new PointF(62, 46), new PointF(72, 36), new PointF(82, 46) });
            } else if (action == "camera") {
                using (var camera = Rounded(28, 30, 56, 50, 10)) g.DrawPath(line, camera);
                g.DrawLines(other, new[] { new PointF(96, 50), new PointF(116, 38), new PointF(116, 72), new PointF(96, 60), new PointF(96, 50) });
            } else {
                g.DrawEllipse(line, 46, 24, 28, 28);
                g.DrawArc(line, 32, 64, 56, 48, 180, 180);
                g.DrawArc(other, 76, 26, 26, 26, 270, 180);
                g.DrawArc(other, 72, 66, 42, 44, 292, 68);
            }
        }
    }

    static void Label(Graphics g, string text, Color color) {
        using (var format = new StringFormat(StringFormatFlags.NoWrap) { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
        using (var brush = new SolidBrush(color))
        using (var font = new Font("Segoe UI Semibold", 25, FontStyle.Regular, GraphicsUnit.Pixel)) g.DrawString(text, font, brush, new RectangleF(-20, 98, Size + 40, 40), format);
    }

    /// How many streams are live now, on red in the corner.
    static void Count(Graphics g, int count) {
        using (var format = new StringFormat(StringFormatFlags.NoWrap) { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
        using (var red = new SolidBrush(Live))
        using (var white = new SolidBrush(Front))
        using (var font = new Font("Segoe UI Semibold", 22, FontStyle.Regular, GraphicsUnit.Pixel)) {
            g.FillEllipse(red, 104, 8, 32, 32);
            g.DrawString(count > 9 ? "9+" : count.ToString(), font, white, new RectangleF(100, 8, 41, 32), format);
        }
    }

    /// The same shapes as in ../../lib/widgets.dart, where they are 83x50.4.
    static void Logo(Graphics g, Color color) {
        var before = g.Save();
        g.TranslateTransform(12, 36);
        g.ScaleTransform(120 / 83f, 120 / 83f);
        using (var brush = new SolidBrush(color)) {
            g.FillPolygon(brush, new[] { new PointF(14.73f, 0), new PointF(.04f, 0), new PointF(12.86f, 39.67f), new PointF(20.06f, 17.06f) });
            g.FillPolygon(brush, new[] { new PointF(69.38f, 0), new PointF(58.79f, 32.47f), new PointF(52.89f, 50.4f), new PointF(66.64f, 50.4f), new PointF(82.99f, 0) });
            g.FillPolygon(brush, new[] {
                new PointF(48.64f, 0), new PointF(35.54f, 0), new PointF(24.88f, 32.18f), new PointF(19.27f, 50.4f),
                new PointF(31.65f, 50.4f), new PointF(41.73f, 19.73f), new PointF(47.06f, 36.72f), new PointF(53.83f, 16.7f),
            });
        }
        g.Restore(before);
    }
}
