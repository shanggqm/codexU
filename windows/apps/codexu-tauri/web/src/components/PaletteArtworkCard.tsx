import { useEffect, useRef, useState, type MouseEvent } from 'react';
import { Check } from 'lucide-react';
import type { PaletteDescriptor, PaletteLocale } from '../utils/paletteCatalog';
import {
  createRandomMotifSeed,
  getSharedMotifEngine,
  restingSeedForPalette,
  type MotifFrameState,
} from '../utils/paletteMotifRenderer';

interface PaletteArtworkCardProps {
  palette: PaletteDescriptor;
  language: PaletteLocale;
  selected: boolean;
  disabled: boolean;
  canAnimate: boolean;
  onSelect: () => void;
}

export function PaletteArtworkCard({
  palette,
  language,
  selected,
  disabled,
  canAnimate,
  onSelect,
}: PaletteArtworkCardProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const buttonRef = useRef<HTMLButtonElement>(null);
  const [hovering, setHovering] = useState(false);
  const [webglReady, setWebglReady] = useState(true);

  const stateRef = useRef<MotifFrameState>({
    time: 0,
    energy: 0,
    pulse: 1,
    entryX: 0.5,
    entryY: 0.5,
    mouseX: 0.5,
    mouseY: 0.5,
    driftX: 0,
    driftY: 0,
    seed: restingSeedForPalette(palette.id),
  });
  const targetSeedRef = useRef(restingSeedForPalette(palette.id));
  const targetMouseRef = useRef({ x: 0.5, y: 0.5 });

  // Draw crisp resting frame once on mount / palette change / resize (0 idle rAF!)
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const engine = getSharedMotifEngine();
    if (!engine) {
      setWebglReady(false);
      return;
    }
    stateRef.current.seed = restingSeedForPalette(palette.id);
    targetSeedRef.current = restingSeedForPalette(palette.id);
    const drawResting = () => {
      engine.draw(canvas, palette, stateRef.current);
    };
    drawResting();
    const ro = new ResizeObserver(drawResting);
    ro.observe(canvas);
    return () => ro.disconnect();
  }, [palette]);

  // Immediately clear hover when window loses focus / becomes hidden / power-save activates
  useEffect(() => {
    if (!canAnimate && hovering) {
      setHovering(false);
    }
  }, [canAnimate, hovering]);

  // Run rAF ONLY while hovering AND window is focused/visible/nominal; hard-stop immediately on unfocus!
  useEffect(() => {
    if (!hovering || !canAnimate || !webglReady) {
      stateRef.current.energy = 0;
      const canvas = canvasRef.current;
      const engine = getSharedMotifEngine();
      if (canvas && engine) {
        engine.draw(canvas, palette, stateRef.current);
      }
      return;
    }

    const canvas = canvasRef.current;
    const engine = getSharedMotifEngine();
    if (!canvas || !engine) return;

    let rafId = 0;
    let lastTs: number | null = null;
    const tick = (ts: number) => {
      if (lastTs === null) lastTs = ts;
      const dt = Math.min(Math.max((ts - lastTs) / 1000, 0.001), 0.05);
      lastTs = ts;

      const s = stateRef.current;
      const target = targetSeedRef.current;
      const m = targetMouseRef.current;

      const mouseBlend = Math.min(1, dt * 10);
      s.mouseX += (m.x - s.mouseX) * mouseBlend;
      s.mouseY += (m.y - s.mouseY) * mouseBlend;

      const seedBlend = Math.min(1, dt * 2.6);
      s.seed.flowAngle += (target.flowAngle - s.seed.flowAngle) * seedBlend;
      s.seed.spinDir += (target.spinDir - s.seed.spinDir) * seedBlend;
      s.seed.focusX += (target.focusX - s.seed.focusX) * seedBlend;
      s.seed.focusY += (target.focusY - s.seed.focusY) * seedBlend;
      s.seed.scaleMod += (target.scaleMod - s.seed.scaleMod) * seedBlend;
      s.seed.speedMod += (target.speedMod - s.seed.speedMod) * seedBlend;

      s.energy = Math.min(1, s.energy + dt * 3.6);
      s.pulse = Math.min(1, s.pulse + dt * 1.1);
      const vel = (0.14 + 1.02 * s.energy) * s.seed.speedMod;
      s.time += dt * vel;
      s.driftX += Math.cos(s.seed.flowAngle) * dt * 0.48 * s.energy * s.seed.speedMod;
      s.driftY += Math.sin(s.seed.flowAngle) * dt * 0.48 * s.energy * s.seed.speedMod;

      engine.draw(canvas, palette, s);
      rafId = requestAnimationFrame(tick);
    };

    rafId = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(rafId);
    };
  }, [hovering, canAnimate, webglReady, palette]);

  const readPointerUv = (event: MouseEvent<HTMLButtonElement>) => {
    const rect = buttonRef.current?.getBoundingClientRect();
    if (!rect || rect.width <= 0 || rect.height <= 0) return { x: 0.5, y: 0.5 };
    return {
      x: Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width)),
      y: Math.max(0, Math.min(1, (event.clientY - rect.top) / rect.height)),
    };
  };

  const handleMouseEnter = (event: MouseEvent<HTMLButtonElement>) => {
    if (!canAnimate) return;
    const uv = readPointerUv(event);
    const s = stateRef.current;
    s.entryX = uv.x;
    s.entryY = uv.y;
    s.mouseX = uv.x;
    s.mouseY = uv.y;
    s.pulse = 0;
    targetMouseRef.current = uv;
    targetSeedRef.current = createRandomMotifSeed(s.seed);
    setHovering(true);
  };

  const handleMouseMove = (event: MouseEvent<HTMLButtonElement>) => {
    if (!hovering || !canAnimate) return;
    targetMouseRef.current = readPointerUv(event);
  };

  const handleMouseLeave = () => {
    setHovering(false);
  };

  const fallbackBg = `linear-gradient(90deg, ${palette.light.accent.primaryLight} 0%, ${palette.light.accent.primary} 49.5%, ${palette.dark.accent.primaryStrong} 50.5%, ${palette.dark.accent.secondaryStrong} 100%)`;

  return (
    <button
      ref={buttonRef}
      type="button"
      onClick={onSelect}
      onMouseEnter={handleMouseEnter}
      onMouseMove={handleMouseMove}
      onMouseLeave={handleMouseLeave}
      disabled={disabled}
      title={palette.shortDescription[language]}
      aria-pressed={selected}
      className={`group relative overflow-hidden rounded-xl text-left transition-all duration-200 focus:outline-none ${
        selected ? 'ring-2 ring-offset-1 ring-offset-transparent' : 'border border-white/25'
      } ${hovering && canAnimate ? 'scale-[1.012] brightness-105 shadow-md' : 'shadow-sm'}`}
      style={{
        aspectRatio: '2.15 / 1',
        borderColor: selected ? palette.light.selection.focusRing : undefined,
        boxShadow: selected ? `0 0 0 2px ${palette.light.selection.focusRing}` : undefined,
        background: fallbackBg,
      }}
    >
      {webglReady && (
        <canvas
          ref={canvasRef}
          aria-hidden="true"
          className="absolute inset-0 w-full h-full block pointer-events-none"
        />
      )}

      <span className="absolute inset-0 flex items-center justify-center px-2 pointer-events-none">
        <span
          className="px-3 py-1 rounded-full text-center"
          style={{
            background: 'rgba(10, 12, 18, 0.34)',
            backdropFilter: 'blur(8px)',
            WebkitBackdropFilter: 'blur(8px)',
            border: '1px solid rgba(255, 255, 255, 0.32)',
          }}
        >
          <span className="block text-xs font-semibold text-white leading-tight">
            {palette.displayName[language]}
          </span>
          <span className="block text-[10px] text-white/80 leading-tight truncate max-w-[140px]">
            {palette.shortDescription[language]}
          </span>
        </span>
      </span>

      {selected && (
        <span
          aria-hidden="true"
          className="absolute top-1.5 right-1.5 w-5 h-5 rounded-full flex items-center justify-center text-white pointer-events-none"
          style={{
            background: 'rgba(10, 12, 18, 0.42)',
            border: '1px solid rgba(255, 255, 255, 0.5)',
          }}
        >
          <Check size={11} strokeWidth={2.8} />
        </span>
      )}
    </button>
  );
}
