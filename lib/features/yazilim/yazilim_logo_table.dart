import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

ThemeData yazilimLogoTheme() {
  final base = ThemeData(
    brightness: Brightness.light,
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF5E35B1),
      brightness: Brightness.light,
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: Colors.white,
    textTheme: GoogleFonts.interTextTheme(base.textTheme).apply(
      bodyColor: const Color(0xFF111827),
      displayColor: const Color(0xFF111827),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      labelStyle: TextStyle(color: Color(0xFF4B5563)),
      hintStyle: TextStyle(color: Color(0xFF6B7280)),
      border: OutlineInputBorder(),
    ),
  );
}

class YazilimLogoSurface extends StatelessWidget {
  const YazilimLogoSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      textStyle: GoogleFonts.inter(color: const Color(0xFF111827), fontSize: 13),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: child,
      ),
    );
  }
}

class YazilimLogoColumn {
  const YazilimLogoColumn(this.label, {this.width = 120, this.align = TextAlign.left});

  final String label;
  final double width;
  final TextAlign align;
}

class YazilimLogoTable extends StatelessWidget {
  const YazilimLogoTable({
    super.key,
    required this.columns,
    required this.rows,
    this.emptyText = 'Kayıt bulunamadı',
    this.footer,
  });

  final List<YazilimLogoColumn> columns;
  final List<List<Widget>> rows;
  final String emptyText;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : columns.fold<double>(0, (sum, column) => sum + column.width);
        final raw = columns.fold<double>(0, (sum, column) => sum + column.width);
        final scale = raw <= 0 ? 1.0 : available / raw;
        final widths = [for (final column in columns) column.width * scale];
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  children: [
                    _header(widths),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(
                              child: Text(
                                emptyText,
                                style: GoogleFonts.inter(color: const Color(0xFF6B7280)),
                              ),
                            )
                          : ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (context, index) => _row(rows[index], index, widths),
                            ),
                    ),
                  ],
                ),
              ),
              if (footer != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                  ),
                  child: footer,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(List<double> widths) {
    return Container(
      height: 44,
      color: const Color(0xFFF3F4F6),
      child: Row(
        children: [
          for (var i = 0; i < columns.length; i++)
            Container(
              width: widths[i],
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: columns[i].align == TextAlign.right
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              decoration: const BoxDecoration(
                border: Border(
                  right: BorderSide(color: Color(0xFFE5E7EB)),
                  bottom: BorderSide(color: Color(0xFFE5E7EB)),
                ),
              ),
              child: Text(
                columns[i].label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF374151),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(List<Widget> cells, int index, List<double> widths) {
    return Container(
      height: 40,
      color: index.isEven ? Colors.white : const Color(0xFFF9FAFB),
      child: Row(
        children: [
          for (var i = 0; i < columns.length; i++)
            Container(
              width: widths[i],
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: columns[i].align == TextAlign.right
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              decoration: const BoxDecoration(
                border: Border(
                  right: BorderSide(color: Color(0xFFEEF0F3)),
                  bottom: BorderSide(color: Color(0xFFEEF0F3)),
                ),
              ),
              child: DefaultTextStyle(
                style: GoogleFonts.inter(fontSize: 12.5, color: const Color(0xFF111827)),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                child: i < cells.length ? cells[i] : const SizedBox.shrink(),
              ),
            ),
        ],
      ),
    );
  }
}

class YazilimLogoButton extends StatelessWidget {
  const YazilimLogoButton({
    super.key,
    required this.label,
    required this.color,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final Color color;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13),
      );
    if (icon == null) {
      return FilledButton(onPressed: onPressed, style: style, child: Text(label));
    }
    return FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: style,
    );
  }
}
