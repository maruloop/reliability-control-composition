import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { watch } from 'node:fs'
import { mkdir, mkdtemp, readFile, readdir, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const slug = 'reliability-control-composition'
const book = join(root, 'books', slug)
const configPath = join(book, 'config.yaml')
const chapterList = /^chapters:[ \t]*\r?\n(?:[ \t]+- [a-z0-9-]+\r?\n)*/m
const chapterLinks = /<!-- zenn-pending: (\[[^\]\n]+\]\(\.\/([a-z0-9-]+)\)) -->|(\[[^\]\n]+\]\(\.\/([a-z0-9-]+)\))/g

async function readBook() {
  const files = (await readdir(book)).filter((file) => file.endsWith('.md'))
  const slugs = new Set(files.map((file) => file.slice(0, -3)))
  const chapters = [...slugs]
    .filter((name) => /^\d\d-/.test(name) && !/-(analysis|decisions)$/.test(name))
    .sort()
    .map((practice) => [practice, practice + '-analysis', practice + '-decisions'])
  const all = ['introduction', ...chapters.flat()]
  const config = await readFile(configPath, 'utf8')
  if (!chapterList.test(config) || all.some((name) => !slugs.has(name)) || all.length !== slugs.size) {
    throw new Error('Expected an introduction and three files per numbered chapter.')
  }
  const staged = [...config.match(chapterList)[0].matchAll(/^\s+?- ([a-z0-9-]+)\r?$/gm)]
    .map((match) => match[1])
  return { chapters, all, config, staged }
}

function withChapterList(config, sections) {
  return config.replace(chapterList, 'chapters:\n' + sections.map((name) => '  - ' + name + '\n').join(''))
}

function visibleLinks(markdown, published, known) {
  return markdown.replace(chapterLinks, (original, pending, pendingTarget, active, activeTarget) => {
    const target = pendingTarget ?? activeTarget
    if (!known.has(target)) return original
    const link = pending ?? active
    return published.has(target) ? link : '<!-- zenn-pending: ' + link + ' -->'
  })
}

async function stage(bookInfo, through) {
  const match = /^([1-9]\d*)-([13])$/.exec(through ?? '')
  if (!match) throw new Error('Choose a publication boundary, for example 1-1 or 1-3.')
  const [, chapter, section] = match
  const index = bookInfo.chapters.findIndex(([practice]) => Number(practice.slice(0, 2)) === Number(chapter))
  if (index < 0) throw new Error('Unknown chapter: ' + chapter)

  const included = [
    'introduction',
    ...bookInfo.chapters.slice(0, index).flat(),
    ...bookInfo.chapters[index].slice(0, Number(section)),
  ]
  const published = new Set(included)
  const all = new Set(bookInfo.all)
  const changes = await Promise.all(bookInfo.all.map(async (name) => {
    const path = join(book, name + '.md')
    const source = await readFile(path, 'utf8')
    const updated = visibleLinks(source, published.has(name) ? published : all, all)
    return { path, source, updated }
  }))
  await Promise.all(changes.filter(({ source, updated }) => source !== updated)
    .map(({ path, updated }) => writeFile(path, updated)))
  await writeFile(configPath, withChapterList(bookInfo.config, included))
  console.log('Staged through ' + through + ' (' + included.length + ' Zenn pages).')
}

async function preview(bookInfo, sections, options, watchSource) {
  const all = new Set(bookInfo.all)
  if (!sections.length || sections.some((name) => !all.has(name))) {
    throw new Error('Expected existing chapter slugs in the Zenn configuration.')
  }
  const included = new Set(sections)
  const workspace = await mkdtemp(join(tmpdir(), 'reliability-book-preview-'))
  try {
    const destination = join(workspace, 'books', slug)
    await mkdir(destination, { recursive: true })
    const copyChapter = async (name) => {
      const source = await readFile(join(book, name + '.md'), 'utf8')
      await writeFile(join(destination, name + '.md'), visibleLinks(source, included, all))
    }
    await Promise.all(sections.map(copyChapter))
    await writeFile(join(destination, 'config.yaml'), withChapterList(bookInfo.config, sections))
    await symlink(join(root, 'images'), join(workspace, 'images'))
    const zenn = join(root, 'node_modules', '.bin', 'zenn')
    const live = watchSource && !options.includes('--no-watch')
    let pending = Promise.resolve()
    const watcher = live ? watch(book, (_event, filename) => {
      if (!filename?.endsWith('.md')) return
      const name = filename.slice(0, -3)
      if (!included.has(name)) return
      pending = pending.then(() => copyChapter(name)).catch((error) => {
        if (error.code !== 'ENOENT') console.error(error.message)
      })
    }) : undefined
    const watchOptions = live || options.includes('--no-watch') ? [] : ['--no-watch']
    try {
      const child = spawn(zenn, ['preview', ...watchOptions, ...options], { cwd: workspace, stdio: 'inherit' })
      const interrupt = () => child.kill('SIGINT')
      const terminate = () => child.kill('SIGTERM')
      process.once('SIGINT', interrupt)
      process.once('SIGTERM', terminate)
      try {
        const [code] = await once(child, 'exit')
        process.exitCode = code ?? 0
      } finally {
        process.removeListener('SIGINT', interrupt)
        process.removeListener('SIGTERM', terminate)
      }
    } finally {
      watcher?.close()
      await pending
    }
  } finally {
    await rm(workspace, { recursive: true, force: true })
  }
}

const [command, ...argumentsForCommand] = process.argv.slice(2)
const bookInfo = await readBook()
if (command === 'stage' && argumentsForCommand.length === 1) {
  await stage(bookInfo, argumentsForCommand[0])
} else if (['preview', 'preview-release', 'preview-all'].includes(command)) {
  const sections = command === 'preview-release' ? bookInfo.staged : bookInfo.all
  await preview(bookInfo, sections, argumentsForCommand, command === 'preview')
} else {
  throw new Error('Usage: pnpm book:stage <chapter>-<1|3>, pnpm preview, pnpm preview:release, or pnpm preview:all')
}
