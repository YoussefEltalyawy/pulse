import type { ComponentType } from "react";
import * as L from "lucide-react";
import * as P from "@phosphor-icons/react";
import { useTalyo } from "../lib/look";

// Lucide's icons in the Spotify theme, Phosphor's in Talyo's.

interface Props {
  size?: number;
  className?: string;
  strokeWidth?: number;
  style?: React.CSSProperties;
}

const pair = (Spotify: ComponentType<Props>, Talyo: P.Icon) =>
  function Glyph({ strokeWidth, ...p }: Props) {
    return useTalyo() ? <Talyo {...p} weight={strokeWidth ? "bold" : "regular"} /> : <Spotify {...p} {...(strokeWidth ? { strokeWidth } : {})} />;
  };

export const BarChart3 = pair(L.BarChart3, P.ChartBarIcon);
export const Check = pair(L.Check, P.CheckIcon);
export const Cloud = pair(L.Cloud, P.CloudCheckIcon);
export const CloudOff = pair(L.CloudOff, P.CloudSlashIcon);
export const Disc3 = pair(L.Disc3, P.VinylRecordIcon);
export const Link = pair(L.Link, P.LinkIcon);
export const ListEnd = pair(L.ListEnd, P.QueueIcon);
export const ListMusic = pair(L.ListMusic, P.PlaylistIcon);
export const ListPlus = pair(L.ListPlus, P.ListPlusIcon);
export const ListStart = pair(L.ListStart, P.ArrowBendUpRightIcon);
export const LogOut = pair(L.LogOut, P.SignOutIcon);
export const Pencil = pair(L.Pencil, P.PencilSimpleIcon);
export const Radio = pair(L.Radio, P.RadioIcon);
export const RefreshCw = pair(L.RefreshCw, P.ArrowsClockwiseIcon);
export const Settings = pair(L.Settings, P.GearSixIcon);
export const Sparkles = pair(L.Sparkles, P.SparkleIcon);
export const Trash2 = pair(L.Trash2, P.TrashIcon);
export const User = pair(L.User, P.UserIcon);
