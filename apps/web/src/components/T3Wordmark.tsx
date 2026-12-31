import type { SVGProps } from "react";

export function T3Wordmark(props: SVGProps<SVGSVGElement>) {
  return (
    <svg {...props} viewBox="34 56 188 144" xmlns="http://www.w3.org/2000/svg">
      {/* oxlint-disable-next-line shadcn/no-raw-colors -- T0 Fork brand pink */}
      <g className="text-pink-400">
        <path
          d="M 74 174 C 74 134, 112 138, 112 104"
          fill="none"
          stroke="currentColor"
          strokeWidth="12"
          strokeLinecap="round"
        />
        <circle cx="112" cy="104" r="8.8" fill="none" stroke="currentColor" strokeWidth="5.5" />
      </g>
      <g fill="currentColor">
        <path d="M 37 58 H 111 Q 114 58 114 61 V 75 Q 114 78 111 78 H 84.5 V 184 H 63.5 V 78 H 37 Q 34 78 34 75 V 61 Q 34 58 37 58 Z" />
        <circle cx="74" cy="185" r="12.5" />
      </g>
      {/* oxlint-disable-next-line shadcn/no-raw-colors -- T0 Fork brand pink */}
      <g className="text-pink-400" fill="currentColor">
        <path
          fillRule="evenodd"
          d="M 181 56 C 204 56 222 74 222 97 V 159 C 222 182 204 200 181 200 C 158 200 140 182 140 159 V 97 C 140 74 158 56 181 56 Z M 181 77 C 169.5 77 161 85.5 161 97 V 159 C 161 170.5 169.5 179 181 179 C 192.5 179 201 170.5 201 159 V 97 C 201 85.5 192.5 77 181 77 Z"
        />
        <circle cx="181" cy="128" r="7.5" />
      </g>
    </svg>
  );
}
