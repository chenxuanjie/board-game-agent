export const icons = [
  /* 01 · 可玩桌游（叠放精工卡牌） */
  <svg
    className="art-svg"
    aria-hidden="true"
    viewBox="0 0 160 160"
    fill="none"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <circle
      cx="80"
      cy="80"
      r="56"
      stroke="rgba(248, 213, 138, 0.12)"
      strokeWidth="1"
      strokeDasharray="2 6"
    />
    <rect
      x="40"
      y="34"
      width="60"
      height="82"
      rx="10"
      transform="rotate(-9 70 75)"
      className="art-strokeAccent"
      strokeWidth="1.2"
      opacity="0.72"
    />
    <g className="card-relic-front">
      <rect
        x="52"
        y="36"
        width="62"
        height="84"
        rx="10"
        fill="rgba(16, 12, 9, 0.56)"
        className="art-strokeMain"
        strokeWidth="1.5"
      />
      <rect
        x="60"
        y="44"
        width="46"
        height="68"
        rx="6"
        stroke="rgba(248, 213, 138, 0.25)"
        strokeWidth="1"
      />
      <polygon
        points="83,66 93,78 83,90 73,78"
        className="art-strokeAccent"
        strokeWidth="1.45"
      />
      <circle cx="83" cy="78" r="2.6" fill="#F6D28B" />
      <line
        x1="70"
        y1="102"
        x2="96"
        y2="102"
        className="art-strokeAccent"
        strokeWidth="1.15"
        opacity="0.72"
      />
    </g>
  </svg>,

  /* 02 · 回合计时（精工星盘怀表计时器） */
  <svg
    className="art-svg"
    aria-hidden="true"
    viewBox="0 0 160 160"
    fill="none"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <g className="orbit-ring">
      <circle
        cx="80"
        cy="82"
        r="56"
        stroke="rgba(246, 210, 139, 0.22)"
        strokeWidth="1"
        strokeDasharray="2 7"
      />
      <circle cx="80" cy="26" r="2.4" fill="#F6D28B" />
    </g>
    {/* 怀表顶部表冠 */}
    <path
      d="M72 34 L88 34 M80 34 L80 41"
      className="art-strokeAccent"
      strokeWidth="1.5"
    />
    <path
      d="M107 49 L114 43"
      className="art-strokeAccent"
      strokeWidth="1.35"
      opacity="0.75"
    />
    {/* 主表盘外圈与内环 */}
    <circle
      cx="80"
      cy="82"
      r="41"
      fill="rgba(16, 12, 9, 0.54)"
      className="art-strokeMain"
      strokeWidth="1.45"
    />
    <circle
      cx="80"
      cy="82"
      r="33"
      stroke="rgba(248, 213, 138, 0.18)"
      strokeWidth="1"
      strokeDasharray="1.5 5"
    />
    {/* 四方位主刻度 */}
    <line x1="80" y1="45" x2="80" y2="51" className="art-strokeAccent" strokeWidth="1.6" />
    <line x1="117" y1="82" x2="111" y2="82" className="art-strokeAccent" strokeWidth="1.6" />
    <line x1="80" y1="119" x2="80" y2="113" className="art-strokeAccent" strokeWidth="1.6" />
    <line x1="43" y1="82" x2="49" y2="82" className="art-strokeAccent" strokeWidth="1.6" />
    {/* 辅助小时刻度 */}
    <line x1="98.5" y1="50" x2="96" y2="54.2" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="112" y1="63.5" x2="107.8" y2="66" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="112" y1="100.5" x2="107.8" y2="98" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="98.5" y1="114" x2="96" y2="109.8" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="61.5" y1="114" x2="64" y2="109.8" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="48" y1="100.5" x2="52.2" y2="98" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="48" y1="63.5" x2="52.2" y2="66" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    <line x1="61.5" y1="50" x2="64" y2="54.2" className="art-strokeMain" strokeWidth="1.1" opacity="0.6" />
    {/* 静止短分针 + 聚焦时缓扫秒针 */}
    <line
      x1="80"
      y1="82"
      x2="66"
      y2="72"
      className="art-strokeMain"
      strokeWidth="1.7"
    />
    <g className="timer-hand">
      <line
        x1="80"
        y1="89"
        x2="80"
        y2="54"
        stroke="#FFF4DF"
        strokeWidth="1.75"
      />
      <circle cx="80" cy="54" r="2" fill="#F6D28B" />
    </g>
    <circle
      cx="80"
      cy="82"
      r="3.8"
      fill="#140F0B"
      stroke="#FCE8C4"
      strokeWidth="1.6"
    />
  </svg>,

  /* 03 · 先手决定器（黄铜星盘罗盘） */
  <svg
    className="art-svg"
    aria-hidden="true"
    viewBox="0 0 160 160"
    fill="none"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <circle
      cx="80"
      cy="80"
      r="54"
      stroke="rgba(248, 213, 138, 0.12)"
      strokeWidth="1"
    />
    <polygon
      points="80,32 122,56 122,104 80,128 38,104 38,56"
      fill="rgba(16, 12, 9, 0.45)"
      className="art-strokeMain"
      strokeWidth="1.25"
    />
    <circle
      cx="80"
      cy="80"
      r="36"
      stroke="rgba(246, 210, 139, 0.24)"
      strokeWidth="1"
      strokeDasharray="2 5"
    />
    <g className="astrolabe-needle">
      <polygon
        points="80,38 86,80 74,80"
        fill="rgba(246, 210, 139, 0.24)"
        stroke="#F6D28B"
        strokeWidth="1.5"
      />
      <polygon
        points="80,120 85,80 75,80"
        className="art-strokeMain"
        strokeWidth="1.2"
        opacity="0.65"
      />
      <circle
        cx="80"
        cy="80"
        r="4.5"
        fill="#140F0B"
        stroke="#FCE8C4"
        strokeWidth="1.8"
      />
    </g>
  </svg>,

  /* 04 · 桌游资料库（展开典籍与书签） */
  <svg
    className="art-svg"
    aria-hidden="true"
    viewBox="0 0 160 160"
    fill="none"
    strokeLinecap="round"
    strokeLinejoin="round"
  >
    <circle
      cx="80"
      cy="80"
      r="56"
      stroke="rgba(248, 213, 138, 0.10)"
      strokeWidth="1"
      strokeDasharray="2 6"
    />
    <path
      d="M30 50 C48 44, 66 47, 80 56 C94 47, 112 44, 130 50 L130 112 C112 106, 94 109, 80 118 C66 109, 48 106, 30 112 Z"
      fill="rgba(16, 12, 9, 0.50)"
      className="art-strokeMain"
      strokeWidth="1.4"
    />
    <line
      x1="80"
      y1="56"
      x2="80"
      y2="118"
      className="art-strokeMain"
      strokeWidth="1.25"
    />
    <line
      x1="42"
      y1="68"
      x2="68"
      y2="70"
      stroke="rgba(248, 213, 138, 0.36)"
      strokeWidth="1.35"
    />
    <line
      x1="42"
      y1="80"
      x2="68"
      y2="82"
      stroke="rgba(248, 213, 138, 0.26)"
      strokeWidth="1.35"
    />
    <line
      x1="42"
      y1="92"
      x2="60"
      y2="93.5"
      stroke="rgba(248, 213, 138, 0.20)"
      strokeWidth="1.35"
    />
    <path
      d="M97 48 L97 79 L104 73.5 L111 79 L111 47.5 Z"
      fill="rgba(246, 210, 139, 0.18)"
      className="art-strokeAccent codex-bookmark"
      strokeWidth="1.45"
    />
    <polygon
      points="104,89 111,95 104,101 97,95"
      className="art-strokeAccent"
      strokeWidth="1.2"
      opacity="0.82"
    />
  </svg>,
];
