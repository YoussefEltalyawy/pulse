import type { ReactNode } from "react";
import * as P from "@phosphor-icons/react";
import { useTalyo } from "../lib/look";

// Pulse's own icons, drawn on a 24-unit grid: solid shapes and 2-unit strokes that stay crisp at 16 px.

interface IconProps {
  size?: number;
  className?: string;
}

const solid = (body: ReactNode) =>
  function Icon({ size = 16, className }: IconProps) {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" className={className} aria-hidden>
        {body}
      </svg>
    );
  };
const line = (body: ReactNode, width = 2) =>
  function Icon({ size = 16, className }: IconProps) {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={width} strokeLinecap="round" strokeLinejoin="round" className={className} aria-hidden>
        {body}
      </svg>
    );
  };

/** An icon with its own form in Talyo's theme. */
const or = (Spotify: (p: IconProps) => ReactNode, Talyo: P.Icon | ((p: IconProps) => ReactNode), weight?: P.IconWeight) =>
  function Icon(p: IconProps) {
    const T = Talyo as P.Icon;
    return useTalyo() ? <T {...p} {...(weight ? { weight } : {})} /> : <Spotify {...p} />;
  };
/** Solid player shapes with soft corners, as in YEX. */
const soft = (body: ReactNode) =>
  function Icon({ size = 16, className }: IconProps) {
    return (
      <svg width={size} height={size} viewBox="0 0 256 256" fill="currentColor" stroke="currentColor" strokeLinejoin="round" strokeWidth={0} className={className} aria-hidden>
        {body}
      </svg>
    );
  };

export const PlayIcon = or(
  solid(<path d="M6 3.9v16.2c0 .9 1 1.5 1.8 1l13.5-8.1a1.2 1.2 0 0 0 0-2L7.8 2.9C7 2.400 6 3 6 3.900z" />),
  soft(<path d="M70 54v148l126-74z" strokeWidth={36} />)
);
export const PauseIcon = or(
  solid(<path d="M6 3h3.500c.6 0 1 .4 1 1v16c0 .6-.4 1-1 1H6c-.6 0-1-.4-1-1V4c0-.6.4-1 1-1zm8.500 0H18c.6 0 1 .4 1 1v16c0 .6-.4 1-1 1h-3.500c-.6 0-1-.4-1-1V4c0-.6.4-1 1-1z" />),
  soft(<path d="M80 48h6a24 24 0 0 1 24 24v112a24 24 0 0 1-24 24h-6a24 24 0 0 1-24-24V72a24 24 0 0 1 24-24zm90 0h6a24 24 0 0 1 24 24v112a24 24 0 0 1-24 24h-6a24 24 0 0 1-24-24V72a24 24 0 0 1 24-24z" />)
);
export const NextIcon = or(
  solid(<path d="M4 4.300v15.400c0 .9 1 1.400 1.700.9L17 13.100V20c0 .6.4 1 1 1h1.500c.6 0 1-.4 1-1V4c0-.6-.4-1-1-1H18c-.6 0-1 .4-1 1v6.900L5.700 3.400C5 2.900 4 3.400 4 4.300z" />),
  soft(<><path d="M52 62v132l108-66z" strokeWidth={34} /><rect x={186} y={46} width={32} height={164} rx={16} /></>)
);
export const PreviousIcon = or(
  solid(<path d="M20 4.300v15.400c0 .9-1 1.400-1.700.9L7 13.100V20c0 .6-.4 1-1 1H4.500c-.6 0-1-.4-1-1V4c0-.6.400-1 1-1H6c.6 0 1 .4 1 1v6.900l11.300-7.500c.7-.5 1.700 0 1.700.9z" />),
  soft(<><path d="M204 62v132L96 128z" strokeWidth={34} /><rect x={38} y={46} width={32} height={164} rx={16} /></>)
);
export const ShuffleIcon = or(
  line(<path d="M2 6.500h3.500c1.600 0 3 .8 3.900 2.100l4.700 6.800a4.800 4.800 0 0 0 3.900 2.100h3.500M2 17.500h3.500c1.600 0 3-.8 3.900-2.100l.6-.9M13.400 9.500l.7-.9A4.800 4.800 0 0 1 18 6.500h3.500M18.700 3.500l3 3-3 3M18.700 14.500l3 3-3 3" />),
  P.ShuffleIcon
);
export const RepeatIcon = or(
  line(<path d="M14 2.500l3 3-3 3M17 5.500H7a4.500 4.500 0 0 0-4.500 4.500v3A4.500 4.500 0 0 0 5 17M10 21.500l-3-3 3-3M7 18.500h10a4.500 4.500 0 0 0 4.500-4.500v-3A4.500 4.500 0 0 0 19 7" />),
  P.RepeatIcon
);
export const RepeatOneIcon = or(
  line(
  <>
    <path d="M12 21.500l-3-3 3-3M9 18.500h8a4.500 4.500 0 0 0 4.500-4.500v-3.500M2.500 14v-4A4.500 4.500 0 0 1 7 5.500h5M4.500 18A4.500 4.500 0 0 1 2.500 14" />
    <path d="M17.200 3.800L19.300 2.300V8" strokeWidth={2.200} />
  </>
),
  P.RepeatOnceIcon
);
export const HomeIcon = or(
  line(<path d="M4 10.200V20a1 1 0 0 0 1 1h4.500v-6h5v6H19a1 1 0 0 0 1-1v-9.800L12 3.500z" />, 2.200),
  P.HouseIcon
);
export const HomeFilledIcon = or(
  solid(<path d="M13 2.400a1.600 1.600 0 0 0-2 0L3.600 8.700a1.600 1.600 0 0 0-.6 1.200V20a1.500 1.500 0 0 0 1.500 1.500H9a.5.5 0 0 0 .5-.5v-5.500a.5.500 0 0 1 .5-.5h4a.5.5 0 0 1 .5.5V21a.5.5 0 0 0 .5.5h4.500A1.500 1.500 0 0 0 21 20V9.900a1.600 1.600 0 0 0-.6-1.200z" />),
  P.HouseIcon, "fill"
);
export const SearchIcon = or(
  line(
  <>
    <circle cx="10.500" cy="10.500" r="7" />
    <path d="M15.800 15.800L21 21" />
  </>,
  2.200
),
  P.MagnifyingGlassIcon
);
export const BrowseIcon = or(
  line(
  <>
    <path d="M3.500 11.500h17l-1.300 8.700a1 1 0 0 1-1 .8H5.800a1 1 0 0 1-1-.8z" />
    <path d="M5.500 7.500h13M8 3.500h8" />
  </>
),
  P.SquaresFourIcon
);
export const LibraryIcon = line(<path d="M4 3.500v17M9.500 3.500v17M14.500 4.300l5.300 15.800" strokeWidth={2.400} />);
export const LibraryFilledIcon = solid(<path d="M3 3.500A1.500 1.500 0 0 1 4.500 2h1A1.500 1.500 0 0 1 7 3.500v17A1.500 1.500 0 0 1 5.500 22h-1A1.500 1.500 0 0 1 3 20.500zM9 3.500A1.500 1.500 0 0 1 10.500 2h1A1.500 1.500 0 0 1 13 3.500v17a1.500 1.500 0 0 1-1.500 1.500h-1A1.500 1.500 0 0 1 9 20.500zM14.300 4.500a1 1 0 0 1 .7-1.200l1.500-.4a1 1 0 0 1 1.200.7l4.200 15.800a1 1 0 0 1-.7 1.200l-1.500.4a1 1 0 0 1-1.200-.7z" />);
export const PlusIcon = or(
  line(<path d="M12 4.500v15M4.500 12h15" />, 2.300),
  P.PlusIcon
);
export const AddIcon = or(
  line(
  <>
    <circle cx="12" cy="12" r="9.500" />
    <path d="M12 7.500v9M7.500 12h9" />
  </>
),
  P.HeartIcon
);
export const AddedIcon = or(
  solid(<path fillRule="evenodd" d="M12 1.500a10.500 10.500 0 1 0 0 21 10.500 10.500 0 0 0 0-21zm5.200 7.900a1.100 1.100 0 0 0-1.600-1.500l-5.100 5.500-2.100-2.100a1.100 1.100 0 0 0-1.600 1.600l2.900 2.900c.4.400 1.200.4 1.600 0z" />),
  P.HeartIcon, "fill"
);
export const HeartIcon = or(
  solid(<path d="M12 21.200l-8.300-8.300a5.600 5.600 0 0 1 0-8 5.700 5.700 0 0 1 8 0l.3.300.300-.3a5.700 5.700 0 0 1 8 0 5.600 5.600 0 0 1 0 8z" />),
  P.HeartIcon, "fill"
);
export const QueueIcon = or(
  line(
  <>
    <path d="M3 15h18M3 20.500h18" />
    <rect x="3" y="3.500" width="18" height="6.500" rx="2.500" />
  </>
),
  P.QueueIcon
);
export const LyricsIcon = or(
  line(
  <>
    <circle cx="15.500" cy="8" r="5.200" />
    <path d="M11.300 6.500L3.300 18a1.500 1.500 0 0 0 .2 2 1.500 1.500 0 0 0 2 .2L17 12.800M10.500 9.500l3.800 3.800" />
  </>
),
  P.MicrophoneStageIcon
);
export const NowPlayingIcon = or(
  line(
  <>
    <rect x="3" y="3.500" width="18" height="17" rx="2.500" />
    <path d="M10 8.700v6.600l5.500-3.300z" fill="currentColor" strokeWidth={1.200} />
  </>
),
  P.VinylRecordIcon
);
const speaker = "M3 9v6a1 1 0 0 0 1 1h3l5.300 4.200a.7.7 0 0 0 1.200-.6V4.400a.7.7 0 0 0-1.200-.6L7 8H4a1 1 0 0 0-1 1z";
export const VolumeHighIcon = or(
  line(<path d={`${speaker}M17 8.500a5 5 0 0 1 0 7M19.500 5.500a9.200 9.200 0 0 1 0 13`} />),
  P.SpeakerHighIcon
);
export const VolumeLowIcon = or(
  line(<path d={`${speaker}M17 8.500a5 5 0 0 1 0 7`} />),
  P.SpeakerLowIcon
);
export const MutedIcon = or(
  line(<path d={`${speaker}M17 9.500l5 5M22 9.500l-5 5`} />),
  P.SpeakerXIcon
);
export const SpeakerOnIcon = or(
  solid(<path d={`${speaker}M16.300 7.800a1 1 0 0 1 1.400 0 6 6 0 0 1 0 8.400 1 1 0 0 1-1.400-1.400 4 4 0 0 0 0-5.600 1 1 0 0 1 0-1.400zM19 5a1 1 0 0 1 1.400 0 10 10 0 0 1 0 14A1 1 0 0 1 19 17.600a8 8 0 0 0 0-11.200A1 1 0 0 1 19 5z`} />),
  P.SpeakerHighIcon, "fill"
);
export const MoreIcon = or(
  solid(
  <>
    <circle cx="4.500" cy="12" r="2.200" />
    <circle cx="12" cy="12" r="2.200" />
    <circle cx="19.500" cy="12" r="2.200" />
  </>
),
  P.DotsThreeIcon, "bold"
);
export const ClockIcon = or(
  line(
  <>
    <circle cx="12" cy="12" r="9.500" />
    <path d="M12 6.500V12l3.500 3.500" />
  </>
),
  P.ClockIcon
);
export const CloseIcon = or(
  line(<path d="M5 5l14 14M19 5L5 19" />, 2.200),
  P.XIcon
);
export const LeftIcon = or(
  line(<path d="M15.500 4L7.500 12l8 8" />, 2.300),
  P.CaretLeftIcon
);
export const RightIcon = or(
  line(<path d="M8.500 4l8 8-8 8" />, 2.300),
  P.CaretRightIcon
);
export const DownloadIcon = or(
  line(
  <>
    <circle cx="12" cy="12" r="9.500" />
    <path d="M12 7v9M8.300 12.500L12 16.200l3.700-3.700" />
  </>
),
  P.ArrowCircleDownIcon
);
export const DownloadedIcon = or(
  solid(<path fillRule="evenodd" d="M12 1.500a10.500 10.500 0 1 0 0 21 10.500 10.500 0 0 0 0-21zm1.100 5.300v7l2-2a1.100 1.100 0 1 1 1.600 1.600l-3.900 3.900c-.4.400-1.200.4-1.600 0l-3.900-3.900a1.100 1.100 0 1 1 1.600-1.600l2 2v-7a1.100 1.100 0 0 1 2.200 0z" />),
  P.ArrowCircleDownIcon, "fill"
);
export const PinIcon = or(
  solid(<path d="M14.800 1.900a1.300 1.300 0 0 0-2 .2l-3.500 5.100c-1.900-.4-3.900.1-5.400 1.400a1 1 0 0 0 0 1.500L8 14.200l-5.700 5.700a1 1 0 0 0 0 1.400 1 1 0 0 0 1.400 0l5.700-5.700 4.200 4.200a1 1 0 0 0 1.500-.1 6.500 6.500 0 0 0 1.300-5.300l5.200-3.600a1.300 1.300 0 0 0 .2-2z" />),
  P.PushPinIcon, "fill"
);
export const NoteIcon = or(
  line(
  <>
    <circle cx="6.500" cy="18" r="3" />
    <circle cx="17.500" cy="16" r="3" />
    <path d="M9.500 18V5.500l11-2V16" />
  </>
),
  P.MusicNotesIcon
);
export const SpinnerIcon = ({ size = 16, className = "" }: IconProps) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.600" strokeLinecap="round" className={`spin ${className}`} aria-hidden>
    <path d="M12 2.500a9.500 9.500 0 1 1-9.500 9.500" />
  </svg>
);
