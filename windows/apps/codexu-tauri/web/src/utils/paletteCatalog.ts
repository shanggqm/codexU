import defaultDark from '../../../../../../Resources/Palettes/codexu.default/tokens/dark.json';
import defaultLight from '../../../../../../Resources/Palettes/codexu.default/tokens/light.json';
import porcelainDark from '../../../../../../Resources/Palettes/codexu.blue-white-porcelain/tokens/dark.json';
import porcelainLight from '../../../../../../Resources/Palettes/codexu.blue-white-porcelain/tokens/light.json';
import dunhuangDark from '../../../../../../Resources/Palettes/codexu.dunhuang-apsara/tokens/dark.json';
import dunhuangLight from '../../../../../../Resources/Palettes/codexu.dunhuang-apsara/tokens/light.json';
import forbiddenCityDark from '../../../../../../Resources/Palettes/codexu.forbidden-city-red/tokens/dark.json';
import forbiddenCityLight from '../../../../../../Resources/Palettes/codexu.forbidden-city-red/tokens/light.json';
import orchidDark from '../../../../../../Resources/Palettes/codexu.orchid-dawn/tokens/dark.json';
import orchidLight from '../../../../../../Resources/Palettes/codexu.orchid-dawn/tokens/light.json';
import landscapeDark from '../../../../../../Resources/Palettes/codexu.thousand-li-landscape/tokens/dark.json';
import landscapeLight from '../../../../../../Resources/Palettes/codexu.thousand-li-landscape/tokens/light.json';
import inkWashDark from '../../../../../../Resources/Palettes/codexu.ink-wash/tokens/dark.json';
import inkWashLight from '../../../../../../Resources/Palettes/codexu.ink-wash/tokens/light.json';
import gildedGinkgoDark from '../../../../../../Resources/Palettes/codexu.gilded-ginkgo/tokens/dark.json';
import gildedGinkgoLight from '../../../../../../Resources/Palettes/codexu.gilded-ginkgo/tokens/light.json';
import sakuraMistDark from '../../../../../../Resources/Palettes/codexu.sakura-mist/tokens/dark.json';
import sakuraMistLight from '../../../../../../Resources/Palettes/codexu.sakura-mist/tokens/light.json';
import arcticAuroraDark from '../../../../../../Resources/Palettes/codexu.arctic-aurora/tokens/dark.json';
import arcticAuroraLight from '../../../../../../Resources/Palettes/codexu.arctic-aurora/tokens/light.json';
import celestialIndigoDark from '../../../../../../Resources/Palettes/codexu.celestial-indigo/tokens/dark.json';
import celestialIndigoLight from '../../../../../../Resources/Palettes/codexu.celestial-indigo/tokens/light.json';
import sunsetCoralDark from '../../../../../../Resources/Palettes/codexu.sunset-coral/tokens/dark.json';
import sunsetCoralLight from '../../../../../../Resources/Palettes/codexu.sunset-coral/tokens/light.json';

export type PaletteArtworkMotif =
  | 'prism'
  | 'porcelain'
  | 'dunhuang'
  | 'palace'
  | 'monterey'
  | 'landscape'
  | 'ink'
  | 'ginkgo'
  | 'sakura'
  | 'aurora'
  | 'celestial'
  | 'ocean';

export type PaletteTokens = {
  accent: {
    primary: string;
    primaryStrong: string;
    primaryLight: string;
    secondary: string;
    secondaryStrong: string;
    highlight: string;
  };
  quota: {
    primary: { start: string; end: string; track: string; label: string };
    secondary: { start: string; end: string; track: string; label: string };
  };
  data: {
    tokenInput: string;
    tokenCached: string;
    tokenOutput: string;
    zero?: string;
    series: string[];
    modelSeries: string[];
    heatmap: string[];
    valueProgress: string[];
    milestones: string[];
    tokenInputLabel?: string;
  };
  selection: {
    foreground: string;
    fill: string;
    stroke: string;
    focusRing: string;
  };
  ornament: {
    ink: string;
    inkSoft: string;
    secondaryInk: string;
    highlight: string;
    metal: string;
  };
  surfaceTint: {
    color: string;
    maximumOpacity: number;
  };
};

export type PaletteId =
  | 'codexu.default'
  | 'codexu.blue-white-porcelain'
  | 'codexu.dunhuang-apsara'
  | 'codexu.forbidden-city-red'
  | 'codexu.orchid-dawn'
  | 'codexu.thousand-li-landscape'
  | 'codexu.ink-wash'
  | 'codexu.gilded-ginkgo'
  | 'codexu.sakura-mist'
  | 'codexu.arctic-aurora'
  | 'codexu.celestial-indigo'
  | 'codexu.sunset-coral';

export type PaletteLocale = 'zh-Hans' | 'en';

export interface PaletteDescriptor {
  id: PaletteId;
  artworkMotif: PaletteArtworkMotif;
  displayName: Record<PaletteLocale, string>;
  shortDescription: Record<PaletteLocale, string>;
  light: PaletteTokens;
  dark: PaletteTokens;
}

export const DEFAULT_PALETTE_ID: PaletteId = 'codexu.default';

export const PALETTE_CATALOG: readonly PaletteDescriptor[] = [
  {
    id: 'codexu.default',
    artworkMotif: 'prism',
    displayName: { 'zh-Hans': '默认', en: 'Default' },
    shortDescription: {
      'zh-Hans': 'codexU 经典蓝紫配色',
      en: 'The classic codexU blue and violet palette',
    },
    light: defaultLight as PaletteTokens,
    dark: defaultDark as PaletteTokens,
  },
  {
    id: 'codexu.blue-white-porcelain',
    artworkMotif: 'porcelain',
    displayName: { 'zh-Hans': '青花瓷', en: 'Blue & White Porcelain' },
    shortDescription: {
      'zh-Hans': '白瓷钴蓝与宋瓷冰裂纹',
      en: 'Cobalt porcelain with Song celadon crackle',
    },
    light: porcelainLight as PaletteTokens,
    dark: porcelainDark as PaletteTokens,
  },
  {
    id: 'codexu.dunhuang-apsara',
    artworkMotif: 'dunhuang',
    displayName: { 'zh-Hans': '敦煌飞天', en: 'Dunhuang Apsara' },
    shortDescription: {
      'zh-Hans': '石青、飘带朱与飞砂金',
      en: 'Mineral teal, ribbon red, and sand gold',
    },
    light: dunhuangLight as PaletteTokens,
    dark: dunhuangDark as PaletteTokens,
  },
  {
    id: 'codexu.forbidden-city-red',
    artworkMotif: 'palace',
    displayName: { 'zh-Hans': '故宫红墙', en: 'Forbidden City Red' },
    shortDescription: {
      'zh-Hans': '宫墙朱红、琉璃黄与黛瓦灰',
      en: 'Vermilion walls, glazed gold, and roof gray',
    },
    light: forbiddenCityLight as PaletteTokens,
    dark: forbiddenCityDark as PaletteTokens,
  },
  {
    id: 'codexu.orchid-dawn',
    artworkMotif: 'monterey',
    displayName: { 'zh-Hans': '蒙特雷曙霞', en: 'Monterey Dawn' },
    shortDescription: {
      'zh-Hans': '兰紫、霞粉与克制晨橙',
      en: 'Orchid violet, dawn pink, and restrained orange',
    },
    light: orchidLight as PaletteTokens,
    dark: orchidDark as PaletteTokens,
  },
  {
    id: 'codexu.thousand-li-landscape',
    artworkMotif: 'landscape',
    displayName: { 'zh-Hans': '千里江山', en: 'A Thousand Li of Rivers' },
    shortDescription: {
      'zh-Hans': '石青、石绿与绢本金',
      en: 'Mineral blue, green, and silk gold',
    },
    light: landscapeLight as PaletteTokens,
    dark: landscapeDark as PaletteTokens,
  },
  {
    id: 'codexu.ink-wash',
    artworkMotif: 'ink',
    displayName: { 'zh-Hans': '徽墨宣纸', en: 'Ink & Xuan' },
    shortDescription: {
      'zh-Hans': '松烟墨青、烟岚银与古砚金',
      en: 'Pine-soot ink, silver mist, and antique brass',
    },
    light: inkWashLight as PaletteTokens,
    dark: inkWashDark as PaletteTokens,
  },
  {
    id: 'codexu.gilded-ginkgo',
    artworkMotif: 'ginkgo',
    displayName: { 'zh-Hans': '银杏鎏金', en: 'Gilded Ginkgo' },
    shortDescription: {
      'zh-Hans': '深琥珀金、暮秋绛梅与暖香槟',
      en: 'Burnished amber, autumn plum, and champagne gold',
    },
    light: gildedGinkgoLight as PaletteTokens,
    dark: gildedGinkgoDark as PaletteTokens,
  },
  {
    id: 'codexu.sakura-mist',
    artworkMotif: 'sakura',
    displayName: { 'zh-Hans': '绯樱晴岚', en: 'Sakura Mist' },
    shortDescription: {
      'zh-Hans': '绯樱玫瑰、晴岚鸢尾与淡玫瑰金',
      en: 'Rose sakura, spring iris, and soft rose gold',
    },
    light: sakuraMistLight as PaletteTokens,
    dark: sakuraMistDark as PaletteTokens,
  },
  {
    id: 'codexu.arctic-aurora',
    artworkMotif: 'aurora',
    displayName: { 'zh-Hans': '极光冰川', en: 'Arctic Aurora' },
    shortDescription: {
      'zh-Hans': '冰川琉璃青、极夜靛紫与冰翡光',
      en: 'Glacier cyan, polar indigo, and aurora frost',
    },
    light: arcticAuroraLight as PaletteTokens,
    dark: arcticAuroraDark as PaletteTokens,
  },
  {
    id: 'codexu.celestial-indigo',
    artworkMotif: 'celestial',
    displayName: { 'zh-Hans': '星穹靛金', en: 'Celestial Indigo' },
    shortDescription: {
      'zh-Hans': '星夜深靛、铜仪星金与银汉浅蓝',
      en: 'Midnight indigo, astrolabe gold, and starlight blue',
    },
    light: celestialIndigoLight as PaletteTokens,
    dark: celestialIndigoDark as PaletteTokens,
  },
  {
    id: 'codexu.sunset-coral',
    artworkMotif: 'ocean',
    displayName: { 'zh-Hans': '暮海珊瑚', en: 'Sunset Coral' },
    shortDescription: {
      'zh-Hans': '落日珊瑚、暮海深蓝与晚霞杏金',
      en: 'Sunset coral, twilight sea blue, and warm apricot gold',
    },
    light: sunsetCoralLight as PaletteTokens,
    dark: sunsetCoralDark as PaletteTokens,
  },
];

export function resolvePalette(id: string | null | undefined): PaletteDescriptor {
  return PALETTE_CATALOG.find((palette) => palette.id === id) ?? PALETTE_CATALOG[0];
}
