import { useEffect, useState } from 'react';
import { open } from '@tauri-apps/plugin-dialog';
import { FolderOpen, Palette, RefreshCw, Trash2 } from 'lucide-react';
import { invoke } from '@tauri-apps/api/core';
import { getVersion } from '@tauri-apps/api/app';
import { useSettings } from '../hooks/useSettings';
import type { InterfaceLanguage, ThemeMode, TrayDensity } from '../types/settings';
import { isTauriRuntimeAvailable, requireTauriRuntime } from '../utils/tauri';
import { applyAppTheme } from '../utils/appTheme';
import {
  DEFAULT_PALETTE_ID,
  PALETTE_CATALOG,
  type PaletteId,
} from '../utils/paletteCatalog';
import { PaletteArtworkCard } from '../components/PaletteArtworkCard';
import { VisualActivityProvider, useVisualActivity } from '../hooks/useVisualActivity';
import { useI18n } from '../i18n/I18nProvider';

export function Settings() {
  return (
    <VisualActivityProvider>
      <SettingsContent />
    </VisualActivityProvider>
  );
}

function SettingsContent() {
  const canInvokeTauri = isTauriRuntimeAvailable();
  const { ref: paletteGridRef, active: paletteGridActive } = useVisualActivity<HTMLDivElement>();
  const { settings, update, error } = useSettings();
  const { t, language, preference, setPreference } = useI18n();
  const [saved, setSaved] = useState(false);
  const [version, setVersion] = useState<string | null>(null);

  useEffect(() => {
    if (!canInvokeTauri) return;
    let cancelled = false;
    getVersion().then(value => {
      if (!cancelled) setVersion(value);
    }).catch(error => console.warn('Could not read the application version', error));
    return () => { cancelled = true; };
  }, [canInvokeTauri]);

  useEffect(() => {
    applyAppTheme(
      settings?.config.theme ?? 'system',
      settings?.config.palette_id ?? DEFAULT_PALETTE_ID,
    );
  }, [settings?.config.theme, settings?.config.palette_id]);

  if (!settings) {
    if (error) {
      return (
        <div className="h-full flex flex-col windows-glass-page" data-glass-surface="page">
          <header className="mx-4 mt-4 glass-toolbar px-5 py-3 rounded-2xl">
            <h1 className="text-lg font-semibold text-primary">{t('settings.title')}</h1>
          </header>
          <div className="flex-1 p-6">
            <div className="glass-panel p-4 text-sm text-status-error">
              {t('settings.failed', { error: error ?? t('common.unknownError') })}
            </div>
          </div>
        </div>
      );
    }

    return (
      <div className="h-full flex items-center justify-center windows-glass-page" data-glass-surface="page">
        <div className="glass-panel px-6 py-8 text-sm text-secondary">{t('settings.loading')}</div>
      </div>
    );
  }

  const config = settings.config;

  const flashSaved = () => {
    setSaved(true);
    setTimeout(() => setSaved(false), 1500);
  };

  const runUpdate = async (action: () => Promise<unknown>) => {
    try {
      await action();
      flashSaved();
    } catch (e) {
      console.error(e);
    }
  };

  const pickDirectory = async (key: 'codex_root' | 'cache_dir') => {
    if (!canInvokeTauri) {
      return;
    }

    const selected = await open({ directory: true });
    if (selected) {
      await runUpdate(async () => {
        await update({ [key]: selected });
      });
    }
  };

  const handleTheme = async (theme: ThemeMode) => {
    if (!canInvokeTauri) {
      return;
    }

    await runUpdate(async () => {
      await update({ theme });
      applyAppTheme(theme, config.palette_id ?? DEFAULT_PALETTE_ID);
    });
  };

  const handlePalette = async (palette_id: PaletteId) => {
    if (!canInvokeTauri) {
      return;
    }

    await runUpdate(async () => {
      await update({ palette_id });
      applyAppTheme(config.theme, palette_id);
    });
  };

  const handleDensity = async (tray_density: TrayDensity) => {
    if (!canInvokeTauri) {
      return;
    }

    await runUpdate(async () => {
      await update({ tray_density });
    });
  };

  const handleLanguage = async (language: InterfaceLanguage) => {
    if (!canInvokeTauri) return;

    await runUpdate(async () => {
      await setPreference(language);
    });
  };

  const handleInterval = async (e: React.ChangeEvent<HTMLInputElement>) => {
    if (!canInvokeTauri) {
      return;
    }

    const secs = parseInt(e.target.value, 10);
    if (!isNaN(secs)) {
      await runUpdate(async () => {
        await update({ refresh_interval_secs: secs });
      });
    }
  };

  const clearCache = async () => {
    if (!canInvokeTauri) {
      return;
    }

    try {
      requireTauriRuntime();
      await invoke('clear_cache');
      flashSaved();
    } catch (e) {
      console.error(e);
    }
  };

  const refreshUsage = async () => {
    if (!canInvokeTauri) {
      return;
    }

    try {
      requireTauriRuntime();
      await invoke('refresh_usage');
      flashSaved();
    } catch (e) {
      console.error(e);
    }
  };

  return (
    <div id="settings-window-root" className="h-full flex flex-col windows-glass-page" data-glass-surface="page">
      <header className="mx-4 mt-4 glass-toolbar px-5 py-3 rounded-2xl">
        <h1 className="text-lg font-semibold text-primary">{t('settings.title')}</h1>
      </header>

      <main className="flex-1 overflow-auto p-6 md:p-7">
        <div className="max-w-lg mx-auto w-full space-y-6">
          <Section id="settings-section-data-paths" title={t('settings.dataPaths')}>
            <PathField
              label={t('settings.codexDataRoot')}
              value={config.codex_root}
              onBrowse={() => pickDirectory('codex_root')}
            />
            <PathField
              label={t('settings.cacheDirectory')}
              value={config.cache_dir}
              onBrowse={() => pickDirectory('cache_dir')}
            />
          </Section>

          <Section id="settings-section-appearance" title={t('settings.appearance')}>
            <div className="grid grid-cols-3 gap-2">
              {(['light', 'dark', 'system'] as ThemeMode[]).map((themeValue) => (
                <button
                  key={themeValue}
                  onClick={() => handleTheme(themeValue)}
                  disabled={!canInvokeTauri}
                  className={`px-3 py-2 rounded-full text-sm capitalize transition-all ${
                    config.theme === themeValue ? 'glass-button-solid' : 'text-secondary glass-button'
                  }`}
                >
                  {themeValue === 'light'
                    ? t('common.light')
                    : themeValue === 'dark'
                      ? t('common.dark')
                      : t('common.system')}
                </button>
              ))}
            </div>
            <div className="mt-5">
              <div className="flex items-center gap-2 text-sm text-secondary mb-1">
                <Palette size={14} />
                <span>{t('settings.palette')}</span>
              </div>
              <div ref={paletteGridRef} className="grid grid-cols-2 gap-2.5">
                {PALETTE_CATALOG.map((palette) => {
                  const selected = config.palette_id === palette.id;
                  return (
                    <PaletteArtworkCard
                      key={palette.id}
                      palette={palette}
                      language={language}
                      selected={selected}
                      disabled={!canInvokeTauri}
                      canAnimate={paletteGridActive}
                      onSelect={() => handlePalette(palette.id)}
                    />
                  );
                })}
              </div>
            </div>
            <div className="mt-4">
              <p className="block text-sm text-secondary mb-2">{t('settings.interfaceLanguage')}</p>
              <div className="grid grid-cols-3 gap-2">
                {(['auto', 'zh-Hans', 'en'] as InterfaceLanguage[]).map((language) => (
                  <button
                    key={language}
                    onClick={() => handleLanguage(language)}
                    disabled={!canInvokeTauri}
                    className={`px-3 py-2 rounded-full text-sm transition-all ${
                      preference === language ? 'glass-button-solid' : 'text-secondary glass-button'
                    }`}
                  >
                    {language === 'auto'
                      ? t('common.auto')
                      : language === 'zh-Hans'
                        ? t('common.chinese')
                        : t('common.english')}
                  </button>
                ))}
              </div>
            </div>
          </Section>

          <Section id="settings-section-tray" title={t('settings.tray')}>
            <div className="grid grid-cols-3 gap-2">
              {(['minimal', 'classic', 'rich'] as TrayDensity[]).map((d) => (
                <button
                  key={d}
                  onClick={() => handleDensity(d)}
                  disabled={!canInvokeTauri}
                  className={`px-3 py-2 rounded-full text-sm capitalize transition-all ${
                    config.tray_density === d ? 'glass-button-solid' : 'text-secondary glass-button'
                  }`}
                >
                  {d}
                </button>
              ))}
            </div>
          </Section>

          <Section id="settings-section-refresh" title={t('settings.refresh')}>
            <label className="block text-sm text-secondary mb-2">{t('settings.interval')}</label>
            <input
              type="number"
              min={10}
              max={3600}
              value={config.refresh_interval_secs}
              onChange={handleInterval}
              disabled={!canInvokeTauri}
              className="w-full px-3 py-2 glass-input text-primary text-sm"
            />
            <div className="flex gap-3 mt-4">
              <button
                id="settings-refresh-now"
                onClick={refreshUsage}
                disabled={!canInvokeTauri}
                className="flex items-center gap-2 px-4 py-2 rounded-full glass-button-solid text-sm"
              >
                <RefreshCw size={14} /> {t('common.refreshNow')}
              </button>
              <button
                id="settings-clear-cache"
                onClick={clearCache}
                disabled={!canInvokeTauri}
                className="flex items-center gap-2 px-4 py-2 rounded-full glass-button text-status-error border-status-error/30 text-status-error text-sm"
              >
                <Trash2 size={14} /> {t('common.clearCache')}
              </button>
            </div>
          </Section>

          <Section id="settings-section-about" title={t('settings.about')}>
            {version && <p className="text-sm text-secondary" data-app-version={version}>{t('settings.version', { version })}</p>}
            <p className="text-xs text-tertiary mt-2">{t('settings.dataFolder', { path: settings.app_data_dir })}</p>
            <p className="text-xs text-tertiary mt-2">{t('settings.privacy')}</p>
            {!canInvokeTauri && (
              <p className="text-xs text-status-warn mt-3">
                {t('settings.browserWarning')}
              </p>
            )}
          </Section>

          {saved && <p className="text-center text-sm text-status-ok">{t('common.saved')}</p>}
          {error && <p className="text-center text-sm text-status-error">{t('settings.failed', { error })}</p>}
        </div>
      </main>
    </div>
  );
}

function Section({ id, title, children }: { id?: string; title: string; children: React.ReactNode }) {
  return (
    <div id={id} className="glass-panel p-4 sm:p-5">
      <h2 className="text-sm font-semibold text-primary mb-3">{title}</h2>
      {children}
    </div>
  );
}

function PathField({
  label,
  value,
  onBrowse,
}: {
  label: string;
  value: string;
  onBrowse: () => void;
}) {
  return (
    <div className="mb-3 last:mb-0">
      <label className="block text-sm text-secondary mb-1">{label}</label>
      <div className="flex gap-2">
        <input
          readOnly
          value={value}
          className="flex-1 px-3 py-2 glass-input text-primary text-sm truncate"
        />
        <button
          onClick={onBrowse}
          className="px-3 py-2 rounded-full glass-button text-secondary"
        >
          <FolderOpen size={16} />
        </button>
      </div>
    </div>
  );
}
