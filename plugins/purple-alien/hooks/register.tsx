import type { Register } from 'claude-code'

// Widened pixel trace of the "alien monster" glyph (U+1F47E) from Noto Color Emoji.
// Copyright 2022 Google Inc., SIL Open Font License 1.1: http://scripts.sil.org/OFL
// Two pixel rows share each terminal row. '#' body, '.' empty.
const SPRITE = [
  '..#.....#..',
  '...#...#...',
  '#.#######.#',
  '#.#.###.#.#',
  '.#########.',
  '..#######..',
  '...#...#...',
  '..#.....#..',
]

// The glyph's own shading, light at the top to darker at the feet.
const BODY = [
  '#b574c4',
  '#b574c4',
  '#b473c3',
  '#b06fc0',
  '#a866b7',
  '#a05eae',
  '#9b5aa9',
  '#9b5aa9',
] as const

// Starting at -1 leaves half a blank row above and below the 8 pixel rows, so
// the three text lines centre exactly on the sprite.
const ROWS = [-1, 1, 3, 5, 7]

const colorAt = (x: number, y: number) =>
  SPRITE[y]?.[x] === '#' ? BODY[y] : undefined

export const register: Register = on => {
  on('ui.render', { component: 'Welcome' }, ($, e) => {
    const { Box, Text } = $.ui.resolve(e)
    const { version, model, plan, cwd, agent } = e.props
    const details = [model, plan].filter(Boolean).join(' · ')
    const place = [agent && `@${agent}`, cwd].filter(Boolean).join(' · ')

    const cell = (x: number, y: number) => {
      const top = colorAt(x, y)
      const bottom = colorAt(x, y + 1)
      if (top && bottom) {
        return <Text color={top} backgroundColor={bottom}>▀</Text>
      }
      if (top) return <Text color={top}>▀</Text>
      if (bottom) return <Text color={bottom}>▄</Text>
      return <Text> </Text>
    }

    return (
      <Box flexDirection="row" gap={2} marginTop={-1}>
        <Box flexDirection="column" flexShrink={0}>
          {ROWS.map(y => (
            <Box flexDirection="row">
              {[...SPRITE[0]!].map((_, x) => cell(x, y))}
            </Box>
          ))}
        </Box>
        <Box flexDirection="column" flexShrink={1} justifyContent="center">
          <Text wrap="truncate">
            <Text bold>Claude Code</Text> <Text dimColor>v{version}</Text>
          </Text>
          {details ? <Text dimColor wrap="truncate">{details}</Text> : null}
          {place ? <Text dimColor wrap="truncate">{place}</Text> : null}
        </Box>
      </Box>
    )
  })
}
