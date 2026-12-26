export type Game = {
  id: string;
  title: string;
  subtitle: string;
  players: string;
  supported: number[];
  time: string;
  age: number | null;
  category: string;
  intro: string;
  summary: string;
  art: string;
};

export type PairingMode = "account" | "lan";
export type ViewMode = "pairing" | "home";
export type FocusZone = "header" | "cards" | "dock";
export type Panel = "matches" | "timer" | "draw" | "all" | "detail";

export type AccountPairingSnapshot = {
  active: boolean;
  loading: boolean;
  connecting: boolean;
  approved: boolean;
  displayCode: string | null;
  discoveryLabel: string | null;
  qrSize: number | null;
  qrMatrix: string | null;
  notice: string | null;
};

export type LanPairingSnapshot = {
  active: boolean;
  available: boolean;
  address: string | null;
  code: string | null;
  qrSize: number | null;
  qrMatrix: string | null;
  pairedEvents: number;
  notice: string | null;
};

export type TvSessionState = {
  platform: "web" | "android";
  initialView: ViewMode;
  signedIn: boolean;
  displayName: string;
  phoneConnected: boolean;
  onlineLabel: string | null;
  mode: PairingMode;
  lanSupported: boolean;
  accountPairing: AccountPairingSnapshot;
  lanPairing: LanPairingSnapshot;
};

declare global {
  interface Window {
    BoardTv?: { postMessage(message: string): void };
  }
}

export const hosted = !!window.BoardTv || window.parent !== window;

export function tellHost(type: string, fields: Record<string, unknown> = {}) {
  const data = JSON.stringify({ type, ...fields });
  if (window.BoardTv) window.BoardTv.postMessage(data);
  else if (window.parent !== window)
    window.parent.postMessage(data, location.origin);
}

export const previewSession: TvSessionState = {
  platform: "web",
  initialView: "home",
  signedIn: false,
  displayName: "",
  phoneConnected: false,
  onlineLabel: null,
  mode: "account",
  lanSupported: false,
  accountPairing: {
    active: false,
    loading: false,
    connecting: false,
    approved: false,
    displayCode: "DEMO-2026",
    discoveryLabel: "TV01",
    qrSize: null,
    qrMatrix: null,
    notice: null,
  },
  lanPairing: {
    active: false,
    available: false,
    address: null,
    code: null,
    qrSize: null,
    qrMatrix: null,
    pairedEvents: 0,
    notice: null,
  },
};
