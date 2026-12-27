// Stands for the module that only exists inside Claude Code: the parts used here never call it.
export const atom = (_name: unknown, first: unknown): unknown => first
export const read = async (): Promise<unknown> => undefined
export const update = async (): Promise<unknown> => undefined
