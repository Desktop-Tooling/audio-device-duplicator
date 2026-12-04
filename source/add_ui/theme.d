/// Precision Studio Slate & Signal-Teal theme tokens and layered physical shading helpers.
module add_ui.theme;

import std.algorithm : max, min;
import dew;
import dui.theme;

/// Crisp hardware-patchbay studio palette with deep recessed meter wells.
ThemeTokens patchbayStudioTokens() @safe @nogc pure nothrow
{
    ThemeTokens t;
    t.colors.windowBackground          = ColorRgba.rgb(228, 232, 236);
    t.colors.controlBackground         = ColorRgba.rgb(244, 246, 248);
    t.colors.groupedBackground         = ColorRgba.rgb(216, 222, 228);
    t.colors.sidebarBackground         = ColorRgba.rgb(235, 239, 243);
    t.colors.toolbarBackground         = ColorRgba.rgb(20, 24, 30);
    t.colors.label                     = ColorRgba.rgb(22, 26, 32);
    t.colors.secondaryLabel            = ColorRgba.rgb(78, 86, 98);
    t.colors.tertiaryLabel             = ColorRgba.rgb(112, 120, 132);
    t.colors.quaternaryLabel           = ColorRgba.rgb(154, 162, 172);
    t.colors.separator                 = ColorRgba.rgba(142, 152, 164, 145);
    t.colors.accent                    = ColorRgba.rgb(13, 148, 136); // Signal Teal
    t.colors.accentPressed             = ColorRgba.rgb(15, 118, 110);
    t.colors.onAccent                  = ColorRgba.rgb(248, 255, 254);
    t.colors.controlBorder             = ColorRgba.rgba(156, 166, 178, 195);
    t.colors.focusRing                 = ColorRgba.rgba(13, 148, 136, 185);
    t.colors.destructive               = ColorRgba.rgb(185, 28, 28);
    t.colors.onDestructive             = ColorRgba.rgb(255, 250, 250);
    t.colors.textFieldBackground       = ColorRgba.rgb(20, 24, 30);
    t.colors.searchFieldBackground     = ColorRgba.rgb(20, 24, 30);
    t.colors.selectedContentBackground = ColorRgba.rgb(13, 148, 136);
    t.colors.selectedText              = ColorRgba.rgb(255, 255, 255);
    t.colors.checkboxStroke            = ColorRgba.rgb(92, 102, 114);
    t.colors.checkboxFill              = ColorRgba.rgb(13, 148, 136);
    t.colors.switchTrackOff            = ColorRgba.rgb(38, 44, 52);
    t.colors.switchTrackOn             = ColorRgba.rgb(16, 185, 129);
    t.colors.switchThumb               = ColorRgba.rgb(242, 245, 248);

    t.colors.cardBackground            = ColorRgba.rgb(238, 241, 244);
    t.colors.cardBorder                = ColorRgba.rgba(174, 182, 192, 190);
    t.colors.popoverBackground         = ColorRgba.rgb(246, 248, 250);
    t.colors.mutedBackground           = ColorRgba.rgb(214, 220, 226);
    t.colors.hoverBackground           = ColorRgba.rgb(248, 250, 252);
    t.colors.pressedBackground         = ColorRgba.rgb(204, 210, 218);
    t.colors.disabledBackground        = ColorRgba.rgb(212, 216, 222);
    t.colors.disabledLabel             = ColorRgba.rgb(142, 148, 156);
    t.colors.success                   = ColorRgba.rgb(16, 185, 129);
    t.colors.warning                   = ColorRgba.rgb(245, 158, 11);
    t.colors.backdrop                  = ColorRgba.rgba(12, 15, 20, 215);

    t.metrics.radiusControl = 4;
    t.metrics.radiusGroup   = 6;
    t.metrics.radiusSheet   = 8;
    return t;
}

void paintRecessedWell(ref DisplayList list, float x, float y, float w, float h,
    float radius = 4, ColorRgba fill = ColorRgba.rgb(18, 22, 28)) @safe nothrow
{
    list.fillRoundedRect(x, y + 1, w, h, radius, ColorRgba.rgba(255, 255, 255, 135));
    list.fillRoundedRect(x, y, w, h, radius, fill);
    list.fillRect(x + 2, y + 1, w - 4, 2.5f, ColorRgba.rgba(0, 0, 0, 140));
    list.fillRect(x + 1, y + 2, 2.0f, h - 4, ColorRgba.rgba(0, 0, 0, 85));
}

void paintStatusLed(ref DisplayList list, float cx, float cy, float r,
    bool lit, ColorRgba onColor = ColorRgba.rgb(16, 185, 129),
    ColorRgba offColor = ColorRgba.rgb(86, 94, 106)) @safe nothrow
{
    if (lit)
    {
        list.fillRoundedRect(cx - r * 1.9f, cy - r * 1.9f, r * 3.8f, r * 3.8f, r * 1.9f,
            ColorRgba.rgba(onColor.r, onColor.g, onColor.b, 55));
        list.fillRoundedRect(cx - r, cy - r, r * 2, r * 2, r, onColor);
    }
    else
    {
        list.fillRoundedRect(cx - r, cy - r, r * 2, r * 2, r, offColor);
    }
}

void paintHorizontalMeter(ref DisplayList list, float x, float y, float w, float h,
    float level, ColorRgba barColor) @safe nothrow
{
    paintRecessedWell(list, x, y, w, h, 3, ColorRgba.rgb(14, 18, 24));
    const float clamped = min(1.0f, max(0.0f, level));
    const float fillW = (w - 6) * clamped;
    if (fillW > 1.0f)
    {
        list.fillRoundedRect(x + 3, y + 3, fillW, h - 6, 2, barColor);
    }
}
