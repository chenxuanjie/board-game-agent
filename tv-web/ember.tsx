import { useEffect, useRef } from "react";

type Particle = {
  x: number;
  y: number;
  r: number;
  vy: number;
  vx: number;
  phase: number;
  alpha: number;
  depth: number;
};

/**
 * Zero-gravity champagne-gold dust field with focus depth parallax.
 * Respects prefers-reduced-motion (draws one calm static frame) and pauses
 * automatically when hidden or covered by a modal.
 */
export function EmberCanvas({
  parallaxX,
  paused,
}: {
  parallaxX: number;
  paused: boolean;
}) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const targetXRef = useRef(parallaxX);
  const pausedRef = useRef(paused);
  const syncRef = useRef<(() => void) | null>(null);

  targetXRef.current = parallaxX;
  pausedRef.current = paused;

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const motionQuery =
      typeof matchMedia === "function"
        ? matchMedia("(prefers-reduced-motion: reduce)")
        : null;

    let width = 0;
    let height = 0;
    let currentX = targetXRef.current;
    let rafId: number | null = null;
    const COUNT = 36;
    const particles: Particle[] = [];

    function spawn(randomY: boolean): Particle {
      return {
        x: Math.random() * Math.max(width, 1),
        y: randomY ? Math.random() * Math.max(height, 1) : height + 16,
        r: 0.75 + Math.random() * 1.55,
        vy: -(0.12 + Math.random() * 0.28),
        vx: (Math.random() - 0.5) * 0.14,
        phase: Math.random() * Math.PI * 2,
        alpha: 0.14 + Math.random() * 0.34,
        depth: 0.4 + Math.random() * 0.9,
      };
    }

    function drawFrame(advance: boolean) {
      if (!ctx || width <= 0 || height <= 0) return;
      ctx.clearRect(0, 0, width, height);
      if (advance) {
        currentX += (targetXRef.current - currentX) * 0.04;
      }
      for (const p of particles) {
        if (advance) {
          p.y += p.vy;
          p.phase += 0.012;
          p.x += p.vx + Math.sin(p.phase) * 0.12;
          if (p.y < -18) {
            Object.assign(p, spawn(false));
          }
        }
        const drawX = p.x + currentX * p.depth;
        const twinkle = 0.72 + Math.sin(p.phase * 1.8) * 0.28;
        ctx.beginPath();
        ctx.arc(drawX, p.y, p.r, 0, Math.PI * 2);
        ctx.fillStyle = `rgba(246, 210, 139, ${(p.alpha * twinkle).toFixed(3)})`;
        ctx.fill();
      }
    }

    function resize() {
      if (!canvas || !ctx) return;
      const dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      width = window.innerWidth;
      height = window.innerHeight;
      canvas.width = Math.floor(width * dpr);
      canvas.height = Math.floor(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      if (particles.length === 0) {
        for (let i = 0; i < COUNT; i++) particles.push(spawn(true));
      }
      drawFrame(false);
    }

    function stop() {
      if (rafId !== null) {
        cancelAnimationFrame(rafId);
        rafId = null;
      }
    }

    function tick() {
      rafId = null;
      if (document.hidden || pausedRef.current || motionQuery?.matches) {
        return;
      }
      drawFrame(true);
      rafId = requestAnimationFrame(tick);
    }

    function syncLoop() {
      stop();
      if (motionQuery?.matches) {
        drawFrame(false);
        return;
      }
      if (!document.hidden && !pausedRef.current) {
        rafId = requestAnimationFrame(tick);
      }
    }

    resize();
    syncRef.current = syncLoop;
    syncLoop();

    const onVisibility = () => syncLoop();
    const onMotionChange = () => syncLoop();
    window.addEventListener("resize", resize);
    document.addEventListener("visibilitychange", onVisibility);
    motionQuery?.addEventListener?.("change", onMotionChange);

    return () => {
      syncRef.current = null;
      stop();
      window.removeEventListener("resize", resize);
      document.removeEventListener("visibilitychange", onVisibility);
      motionQuery?.removeEventListener?.("change", onMotionChange);
    };
  }, []);

  useEffect(() => {
    syncRef.current?.();
  }, [paused]);

  return <canvas ref={canvasRef} className="ember-canvas" aria-hidden="true" />;
}
