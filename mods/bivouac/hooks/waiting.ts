// The "Waiting on you" block that ends a batch of work: what it leaves for the
// owner has to be in the shared task list too, or it is lost with the session.

const HEAD = /^[\s>*_#-]*(?:(?:still )?waiting on you|en attente de toi|ce qui reste de ton côté|ce qui t['’]attend|il te reste à faire)[\s*_]*(?:\([^)]*\))?[\s*_]*(?:[:—–][\s*_]*(.*))?$/i
// "Nothing for now.", not "None of the three drafts is sent: pick one".
const NOTHING = /^[\s>*_(-]*(?:nothing|none|no open|no action|n\/a|rien|aucune?)\b.{0,24}$/i
const ITEM = /^(?:[-*]|\d+[.)])\s/
const FENCE = /^\s*(?:```|~~~)/
const SECTION = /^\s*(?:#{1,6}\s|\*\*[^*]+\*\*\s*:?\s*$|---+\s*$)/

// What the block leaves open: its items, or its prose when it has no list.
// Undefined when there is no block or it says "nothing". A quoted block
// (inside a code fence) is not one, and the next section is not part of it.
export function waitingIn(answer: string): string[] | undefined {
  let isFenced = false
  let isInside = false
  let said: string[] = []
  for (const line of answer.split('\n')) {
    if (FENCE.test(line)) isFenced = !isFenced
    const head = isFenced ? null : HEAD.exec(line)
    if (head !== null) {
      isInside = true
      said = [head[1] ?? ''].filter(l => l.trim() !== '')
    } else if (isInside && !isFenced && said.length > 0 && SECTION.test(line)) isInside = false
    else if (isInside && line.trim() !== '') said.push(line.trim())
  }
  const items = said.filter(l => ITEM.test(l))
  const left = (items.length > 0 ? items : said.slice(0, 1).some(l => NOTHING.test(l)) ? [] : said).filter(l => !NOTHING.test(l))

  return left.length === 0 ? undefined : left
}

export const REMINDER =
  'Your answer leaves items under "Waiting on you", but the shared task list was not touched this turn. ' +
  'Call mcp__bivouac__open_tasks (load it with ToolSearch if needed): "list" first, then "add" each item that is missing, with who: owner, and "done" for those that are over. ' +
  'Then end with one short line saying what was added; do not repeat your answer.'
