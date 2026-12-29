import { useEffect, useRef, useState } from "react";

export function FirstPlayerCompass({
  players,
  winner,
  onWinner,
}: {
  players: number;
  winner: number;
  onWinner: (seat: number) => void;
}) {
  const [angle, setAngle] = useState(0);
  const [spinning, setSpinning] = useState(false);
  const timerRef = useRef<number | null>(null);
  const angleRef = useRef(0);
  angleRef.current = angle;

  // Cancel any in-flight spin if player count changes or modal unmounts
  useEffect(() => {
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
    setSpinning(false);
  }, [players]);

  useEffect(
    () => () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    },
    [],
  );

  const seats = Array.from({ length: players }, (_, idx) => idx + 1);
  const stepDeg = 360 / players;

  function triggerSpin() {
    if (spinning) return;
    const chosenIdx = Math.floor(Math.random() * players);
    const chosenSeat = chosenIdx + 1;
    const targetDeg = chosenIdx * stepDeg;
    const reduced =
      typeof matchMedia === "function" &&
      matchMedia("(prefers-reduced-motion: reduce)").matches;

    const currentMod = ((angleRef.current % 360) + 360) % 360;
    const extraTurns = reduced ? 0 : 360 * (4 + Math.floor(Math.random() * 2));
    const nextAngle =
      angleRef.current + extraTurns + ((targetDeg - currentMod + 360) % 360);

    setAngle(nextAngle);
    if (reduced) {
      onWinner(chosenSeat);
      return;
    }

    setSpinning(true);
    timerRef.current = window.setTimeout(() => {
      timerRef.current = null;
      setSpinning(false);
      onWinner(chosenSeat);
    }, 2350);
  }

  return (
    <div className="compass-stage">
      {/* 黄铜星盘罗盘 */}
      <div className="compass-dial-wrap">
        <div className="compass-glow" aria-hidden="true" />
        <div className="compass-dial">
          <div className="compass-ring-dashed" aria-hidden="true" />

          {seats.map((seat, idx) => {
            const rad = ((idx * stepDeg - 90) * Math.PI) / 180;
            const radius = players > 8 ? 43 : 41;
            const x = 50 + radius * Math.cos(rad);
            const y = 50 + radius * Math.sin(rad);
            const isWin = !spinning && winner === seat;
            return (
              <div
                key={seat}
                className={`seat-node ${isWin ? "is-winner" : ""}`}
                style={{ left: `${x.toFixed(1)}%`, top: `${y.toFixed(1)}%` }}
              >
                {seat}号
              </div>
            );
          })}

          <div
            className="stage-compass-needle"
            style={{ transform: `rotate(${angle}deg)` }}
            aria-hidden="true"
          >
            <svg viewBox="0 0 120 120" fill="none">
              <defs>
                <linearGradient
                  id="stageNeedleGold"
                  x1="60"
                  y1="12"
                  x2="60"
                  y2="60"
                  gradientUnits="userSpaceOnUse"
                >
                  <stop offset="0%" stopColor="#FFF7E6" />
                  <stop offset="100%" stopColor="#D88732" />
                </linearGradient>
              </defs>
              <polygon points="60,12 68,60 52,60" fill="url(#stageNeedleGold)" />
              <polygon
                points="60,104 66,60 54,60"
                fill="rgba(160, 130, 96, 0.38)"
              />
              <circle
                cx="60"
                cy="60"
                r="8"
                fill="#140F0B"
                stroke="#FCE8C4"
                strokeWidth="2.2"
              />
            </svg>
          </div>
        </div>
      </div>

      {/* 右侧抽签结果面板 */}
      <div className="compass-info">
        <p className="eyebrow">FIRST PLAYER SELECTION</p>
        <output className="compass-output">
          {spinning
            ? "星盘旋转中…"
            : winner
              ? `${winner} 号位先手`
              : `准备就绪 · 共 ${players} 位玩家`}
        </output>
        <p className="compass-sub">
          {spinning
            ? "命运指针正在挑选今夜首家…"
            : winner
              ? `恭喜 ${winner} 号位玩家获得首回合行动权！按确认键可再次抽签。`
              : "按遥控器确认键或点击下方按钮，黄铜罗盘将随机指向今夜的首家起始玩家。"}
        </p>

        <button
          type="button"
          data-start
          disabled={spinning}
          className="btn-amber-gold compass-spin-btn"
          onClick={triggerSpin}
        >
          {spinning
            ? "星盘旋转中…"
            : winner
              ? "再转一次 · 重新抽选"
              : "转动星盘 · 抽选先手"}
        </button>
      </div>
    </div>
  );
}
