// The script writer marks a value that is shown one way and said another way as `{shown|spoken}` (the video-script skill). Pure.

/** The text for the voice: without this it reads the mark-up aloud, both forms of each value, and the captions repeat what it said. */
export const spokenText = (text: string): string => text.replace(/\{([^{}|]+)\|([^{}|]+)\}/g, (_mark, _shown, spoken: string) => spoken.trim());
