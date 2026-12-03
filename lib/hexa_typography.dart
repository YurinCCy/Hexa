const hexaFontFamily = 'ChillDuanHeiSong';
const hexaFontFallback = ['HexaFormula'];
const hexaSmilesFont = 'monospace';

enum HexaFont {
  chill('chill', '寒蝉端黑宋（默认）', hexaFontFamily),
  system('system', '系统无衬线', null);

  const HexaFont(this.preference, this.label, this.family);

  final String preference;
  final String label;
  final String? family;
}
