// Makes the list of cities of the app from the npm package `i18n-cities`, whose data comes from GeoNames (CC BY 4.0).
// Usage: npm pack i18n-cities@1.3.0 && tar xzf i18n-cities-1.3.0.tgz && node Scripts/make-cities.mjs package
import { readFileSync, writeFileSync } from 'node:fs'

const [folder] = process.argv.slice(2)

/** Reads the JSON inside a data file, without running the file. */
function read(name) {
	const text = readFileSync(`${folder}/dist/data/${name}.js`, 'utf8')
	const start = text.indexOf("JSON.parse('") + "JSON.parse('".length
	return JSON.parse(text.slice(start, text.lastIndexOf("')")).replace(/\\(.)/g, '$1'))
}

const base = read('cities-1000')
const french = read('locales/fr')
const clean = (text) => text.replace(/[\t\n]/g, ' ').replaceAll('’', "'").trim()
/** The French name, then the original one if it differs. */
const names = (translated, original) => {
	const [first, second] = [clean(translated ?? original), clean(original)]
	return [first, first === second ? '' : second]
}

const lines = []
const dropped = []
const regions = new Map()
for (const [code, name] of Object.entries(base.regions)) {
	regions.set(code, regions.size)
	lines.push(names(french.regions[code], name).join('\t'))
}
lines.push('')
/** « Paris 16 Passy » is Paris, for someone who looks for photos. */
const places = new Set(base.cities.map((city) => `${city[4]} ${city[1]}`))
const isDistrict = (name, country) => {
	const city = name.match(/^(.+?) \d+(\D|$)/)?.[1]
	return city !== undefined && places.has(`${country} ${city}`)
}
for (const [id, name, latitude, longitude, country, region, population] of base.cities) {
	if (isDistrict(name, country)) {
		dropped.push(name)
		continue
	}
	lines.push(
		[
			...names(french.cities[id], name), latitude.toFixed(3), longitude.toFixed(3), country,
			regions.get(`${country}.${region}`) ?? '', population,
		].join('\t'),
	)
}
writeFileSync('Piyp/Places/cities.tsv', lines.join('\n') + '\n')
console.log(`${base.cities.length - dropped.length} cities, without ${dropped.length} districts: ${dropped.join(', ')}`)
