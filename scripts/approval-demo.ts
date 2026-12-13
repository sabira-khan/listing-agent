import Anthropic from '@anthropic-ai/sdk'
import { createServer } from 'node:http'
import { requestApproval, type AppDeps } from '../src/app'
import { MemoryChannel, type Outgoing } from '../src/channel'
import { loadConfig } from '../src/config'
import { GeoJsonDistrict } from '../src/district'
import { buildDraft } from '../src/intake'
import { OutboxPublisher } from '../src/publish'
import { seedStore } from '../src/seed'
import { createHandler } from '../src/server'
import { Store } from '../src/store'

class ConsoleChannel extends MemoryChannel {
  async send(to: string, message: Outgoing) {
    await super.send(to, message)
    const text = 'text' in message ? message.text : `template ${message.kind === 'template' ? message.name : ''}`
    console.log(`\n[WhatsApp to ${to}]\n${text}`)
  }
}

const config = loadConfig()
if (!config.approvalWebhookUrl || !config.adminPassword) throw new Error('Set APPROVAL_WEBHOOK_URL and ADMIN_PASSWORD first.')
if (!config.ownerPhones.length) config.ownerPhones = ['10000000001']
const directory = GeoJsonDistrict.fromFile(config.districtPath)
const store = new Store()
seedStore(store, directory)
const deps: AppDeps = { config, store, directory, client: new Anthropic({ apiKey: 'unused' }), channel: new ConsoleChannel(), publishers: [new OutboxPublisher('outbox')] }

const [plot = '2561', price = '210000'] = process.argv.slice(2)
const draft = buildDraft({ phase: null, plot, price: Number(price), ownerName: null, ownerPhone: null, notes: null }, directory, 'demo')
if (!draft.listing) throw new Error(draft.problems.join(' '))
const listing = store.insertListing(draft.listing)

const port = Number(process.env.PORT) || 3000
createServer(createHandler(deps)).listen(port, async () => {
  console.log(`Listing agent on :${port}. Created ${listing.code}, sending it for approval.`)
  await requestApproval(listing, deps)
  const event = store.events().find(e => e.listingCode === listing.code && e.action.startsWith('approval'))
  console.log(`\nApproval webhook: ${event?.action}${event?.detail ? ` (${event.detail})` : ''}`)
  setInterval(() => {
    const current = store.getListing(listing.code)
    if (current && current.status !== 'pending') {
      console.log(`\n${listing.code} is now ${current.status}.`)
      process.exit(0)
    }
  }, 1000)
})
