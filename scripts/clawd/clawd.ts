/**
 * What the two apps use of busy-clawd (https://github.com/samyin999/busy-clawd, MIT): the drawing and the wardrobe, without
 * Claude Code around them. `make_clawd.sh` bundles it into Resources/web/clawd/clawd.js. It has no timers, no storage and no
 * network: the app calls it, and it answers with plain values.
 */
import type { Doing, Everyone, Look } from 'busy-clawd/types'
import { nextArrival } from 'busy-clawd/hooks/arrivals'
import { greet, isGreeting, press, step, typing } from 'busy-clawd/hooks/clicks'
import { CREWS } from 'busy-clawd/hooks/crews'
import { begin, betweenOf, dropOf, FRAME_MS, FRAMES_PER_TICK, hear, idleOf, isMoving, move, putsOffArriving, stillOf, tick, timekeeper, timeOf } from 'busy-clawd/hooks/motion'
import { deliver } from 'busy-clawd/hooks/post'
import { frame, HEIGHT, HELPER_WIDTH, JUMP, MOST_HELPERS, PER_COLUMN, PER_ROW, WIDTH } from 'busy-clawd/hooks/scenes'
import type { Part } from 'busy-clawd/hooks/scenes'
import { everyoneFrom, favouritesFrom, isSameEveryone, isSameLook, NOBODY, NOTHING, WARDROBE } from 'busy-clawd/hooks/wardrobe'
// Private in busy-clawd: make_clawd.sh exports them.
import { ALL, alone, HEAD, photoOf, REST, setsFor, withLook, withThis } from 'busy-clawd/hooks/window'
import { NAMES } from './names'

// ---- On the message box ----

let lastArrival: unknown
/** Outfits and favourites come and go as JSON text, which the apps keep without looking into it. */
const read = (text: unknown): unknown => {
  try {
    return JSON.parse(String(text))
  } catch {
    return undefined
  }
}
const text = JSON.stringify

/** One Clawd being drawn. `arrives` has him turn up in one of his ways. */
export const stage = (doing: Doing, outfit: unknown, room: number, arrives: boolean) => {
  if (arrives) lastArrival = nextArrival(lastArrival)
  const live = begin(doing, everyoneFrom(read(outfit)), arrives ? (lastArrival as number) : undefined)
  let isOnTime: ((now: number) => boolean) | undefined
  let frames = 0
  let drawn = ''

  // The same as `draw` in busy-clawd/hooks/clawd.tsx.
  const draw = (isStill: boolean): Part[] => {
    const shown = isStill && live.shown !== undefined ? { act: live.shown.act, t: 18 } : live.shown
    const helpers = isStill
      ? live.helpers.map(helper => ({ ...helper, age: 60, isBlinking: false, ...(helper.leaving !== undefined && { leaving: helper.cut === undefined ? JUMP : 3 }) }))
      : typing(live)
    greet(live, isStill)
    const between = isStill ? stillOf(live) : betweenOf(live)

    return frame(live.scene, isStill ? 18 : timeOf(live), live.computer, shown, { helpers, room }, dropOf(live), isStill ? undefined : idleOf(live), !isStill && live.lids.shut > 0, between)
  }
  const fresh = (isStill: boolean, isForced: boolean): (number | string)[] | null => {
    const parts = draw(isStill).flat() as (number | string)[]
    const key = parts.join()
    if (key === drawn && !isForced) return null
    drawn = key

    return parts
  }

  return {
    hear: (next: Doing): void => hear(live, next),
    wear: (next: unknown): void => { live.wants = everyoneFrom(read(next)) },
    /** How many helpers fit. Everything has moved, so it answers with the whole drawing. */
    resize: (next: number, isStill: boolean): (number | string)[] | null => {
      room = next
      return fresh(isStill, true)
    },
    /** Every FRAME_MS: x, y, width, height and color of each rectangle, all in a row, or null if nothing has changed. */
    frame: (now: number, isWatched: boolean, isStill: boolean): (number | string)[] | null => {
      isOnTime ??= timekeeper(now)
      const isLate = !isOnTime(now)
      if (isLate && putsOffArriving(live)) return null
      frames = (frames + 1) % FRAMES_PER_TICK
      if (frames === 0) tick(live, isWatched && !isStill)
      deliver(live, room, isStill)
      move(live, room, isStill)
      step(live, isStill)
      if (isLate || (frames !== 0 && drawn !== '' && !isMoving(live) && !isGreeting(live))) return null

      return fresh(isStill, false)
    },
    /** A click, in his own pixels. */
    click: (x: number, y: number, isStill: boolean): void =>
      press(live, room, { type: 'down', button: 'left', x: 0, y: 0, fine: { x: x / PER_COLUMN, y: y / PER_ROW } } as never, () => draw(isStill)),
  }
}

/** How many helpers fit in so many of his pixels. */
export const roomIn = (width: number): number => Math.max(0, Math.min(MOST_HELPERS, Math.floor((width - WIDTH) / HELPER_WIDTH)))
export const size = { width: WIDTH, helper: HELPER_WIDTH, height: HEIGHT, frame: FRAME_MS }

// ---- The wardrobe ----

type Slot = keyof Look
type Tab = 'favourites' | 'crews' | 'sets' | Slot
type View = { outfit?: unknown; favourites?: unknown; tab?: Tab; who?: number; part?: 'everyone' | 'him' | 'minis' }
const SLOTS: readonly Slot[] = ['hat', 'clothes', 'accessory']
const titleOf = (who: number): string => (who === 0 ? 'Clawd' : `Mini ${who}`)
const nameIn = (shelf: string, key: string, english: string): string => NAMES[shelf]?.[key] ?? english
const namesOf = (look: Look): string[] =>
  SLOTS.flatMap(slot => {
    const key = look[slot]
    const thing = key === undefined ? undefined : (WARDROBE[slot] as Record<string, { name: string }>)[key]
    return key === undefined || thing === undefined ? [] : [nameIn(slot, key, thing.name)]
  })
const lookOf = ({ him, minis }: Everyone, who: number): Look => (who === 0 ? him : (minis[who - 1] ?? NOTHING))
const crewName = (everyone: Everyone): string =>
  Object.entries(CREWS).filter(([, crew]) => isSameEveryone(crew, everyone)).map(([key, { name }]) => nameIn('crew', key, name))[0]
  ?? (namesOf(everyone.him).slice(0, 2).join(', ') || 'Solo i mini')

/**
 * Everything the window shows, and for each thing that can be pressed what they wear, or the favourites, once it is.
 * Pictures are SVG, with the size they are meant for.
 */
export const wardrobe = (view: View) => {
  const now = everyoneFrom(read(view.outfit))
  const favourites = favouritesFrom(read(view.favourites))
  const { tab = 'crews', who = 0, part = 'everyone' } = view
  const look = lookOf(now, who)
  const isSaved = favourites.some(one => isSameEveryone(one, now))
  const everyoneCard = (id: string, name: string, crew: Everyone) => ({
    id, name, isOn: isSameEveryone(crew, now), picture: photoOf(crew, 2),
    outfit: text({ him: part === 'minis' ? now.him : crew.him, minis: part === 'him' ? now.minis : crew.minis }),
  })
  const cards =
    tab === 'favourites' ? favourites.map(one => everyoneCard(text(one), crewName(one), one))
    : tab === 'crews' ? Object.entries(CREWS).map(([key, crew]) => everyoneCard(key, nameIn('crew', key, crew.name), crew))
    : tab === 'sets' ? setsFor(who).map(({ key, look: set }: { key: string; look: Look }) => {
        const crew = key.replace(/^set-(.*)-\d+$/, '$1')
        const isOneOfSeveral = setsFor(who).filter((other: { key: string }) => other.key.replace(/-\d+$/, '') === key.replace(/-\d+$/, '')).length > 1
        const name = nameIn('crew', crew, CREWS[crew]?.name ?? crew)
        return { id: key, name: isOneOfSeveral ? `${name} ${Number(key.match(/\d+$/)?.[0]) + 1}` : name, isOn: isSameLook(set, look), picture: alone(who, set, ALL, 8 / 3), outfit: text(withLook(now, who, set)) }
      })
    : Object.entries(WARDROBE[tab] as Record<string, { name: string }>).map(([key, { name }]) => ({
        id: `${tab}-${key}`, name: nameIn(tab, key, name), isOn: look[tab] === key,
        picture: alone(who, { [tab]: key }, tab === 'hat' ? HEAD : REST, 8 / 3), outfit: text(withLook(now, who, withThis(look, tab, key))),
      }))

  return {
    people: [0, 1, 2, 3, 4, 5].map(one => {
      const wears = lookOf(now, one)
      return { title: titleOf(one), wears: namesOf(wears).join(', '), picture: one === 0 ? alone(0, wears, [-22, -31.5, 44, 31.5], 3) : alone(one, wears, ALL, 1.5) }
    }),
    cards,
    isForAll: tab === 'favourites' || tab === 'crews',
    isAnyoneDressed: !isSameEveryone(now, NOBODY),
    isDressed: !isSameLook(look, NOTHING),
    isSaved,
    undressed: text(withLook(now, who, NOTHING)),
    nobody: text(NOBODY),
    toggled: text(favouritesFrom(isSaved ? favourites.filter(one => !isSameEveryone(one, now)) : [now, ...favourites])),
  }
}
