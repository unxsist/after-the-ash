class_name BloomNames
extends RefCounted
## Names in the Bloom tongue (Milestone 6), after the narrative phonology (art/audio/voices.py): open
## syllables, soft consonants (m n l s t v y w h, a tapped r, sh, ts only in "tsu"), pure vowels, and roots
## from the tongue's small lexicon (ora sun, lumi spirit, nalu green, mora hope, elu seed, ilo tree, ami
## friend, tsu water, vani child, wenu well, talo hill...). Tamsu, Liemi, Oraya, Maro.
##
##   BloomNames.make(rng, &"f", taken)   a new name not in `taken` (a Dictionary used as a set)
##   BloomNames.called(name, stage)      "Old Maro", "Little Tamsu", "Liemi"

## The named villagers of the story and Liora herself: never given to anyone else.
const RESERVED := ["Liora", "Ilu", "Oru", "Mimi", "Sela"]

## Roots that make good name beginnings (from the lexicon, softened).
const ROOTS := ["Ora", "Lumi", "Nalu", "Mora", "Elu", "Ilo", "Ami", "Vani", "Wenu", "Talo", "Yasu", "Tuma",
	"Hana", "Lani", "Noa", "Mila", "Tali", "Suri", "Emi", "Ana", "Shai", "Mai", "Wela", "Hiro", "Saya",
	"Tsu", "Rima", "Navi", "Yuna", "Mele", "Lua", "Kalu", "Oya", "Ema", "Heli"]  # (no "Lio": too close to Liora)
## Name endings, leaning feminine or masculine (the tongue barely marks it; this is taste).
const ENDS_F := ["ya", "mi", "la", "na", "e", "ri", "wa", "lia", "ni", "sa", "ra", "lei"]
const ENDS_M := ["ro", "lu", "su", "to", "mo", "nu", "ho", "ru", "o", "an", "vo", "tsu"]
## Syllables for fully made-up names.
const ONSETS := ["m", "n", "l", "s", "t", "v", "y", "w", "h", "r", "sh", "k", ""]
const ONSET_W := [10, 9, 10, 8, 8, 4, 4, 3, 5, 5, 3, 2, 6]
const VOWELS := ["a", "e", "i", "o", "u", "ie", "ai", "ei"]
const VOWEL_W := [11, 7, 9, 8, 7, 2, 2, 1]


## A fresh name for someone of sex &"f" or &"m" (anything else: either). Never one in `taken` or RESERVED.
static func make(rng: RandomNumberGenerator, sex: StringName, taken: Dictionary) -> String:
	for attempt in 40:
		var n := _candidate(rng, sex)
		if n.length() >= 3 and n.length() <= 7 and not taken.has(n) and not n in RESERVED and not n.begins_with("Lio") and _sounds_right(n):
			return n
	# A very big tribe: add a syllable until it is new.
	var base := _candidate(rng, sex)
	while taken.has(base) or base in RESERVED:
		base += ["la", "mi", "nu", "ra"][rng.randi() % 4]
	return base


## How a person is called in toasts: "Old Maro" (elders), "Little Tamsu" (children), "Liemi".
static func called(person_name: String, stage: StringName) -> String:
	match stage:
		&"elder":
			return "Old " + person_name
		&"child", &"toddler":
			return "Little " + person_name
	return person_name


static func _candidate(rng: RandomNumberGenerator, sex: StringName) -> String:
	var fem := sex == &"f" or (sex != &"m" and rng.randf() < 0.5)
	var ends: Array = ENDS_F if fem else ENDS_M
	var n := ""
	match rng.randi() % 5:
		0, 1:
			# a root and an ending: Ora + ya, Nalu + ro
			var root: String = ROOTS[rng.randi() % ROOTS.size()]
			var end: String = ends[rng.randi() % ends.size()]
			n = _join(root, end, rng)
		2:
			# a root alone, or with its last vowel bent toward the ending's lean: Lumi, Taló -> Talo
			n = ROOTS[rng.randi() % ROOTS.size()]
			if rng.randf() < 0.6:
				n = n.substr(0, n.length() - 1) + ("a" if fem else "o") if not n.ends_with("u") else n
		3:
			# two made-up syllables with a soft closing nasal now and then: Tam-su, Lie-mi
			var a := _syllable(rng, true)
			if rng.randf() < 0.25 and not _ends_with_vowel_pair(a):
				a += "m" if rng.randf() < 0.6 else "n"
			n = a + _syllable(rng, false, ends)
		_:
			# three syllables, the last from the endings: Ma-wi-ya
			n = _syllable(rng, true) + _syllable(rng, false) + String(ends[rng.randi() % ends.size()])
			if n.length() > 7:
				n = _syllable(rng, true) + String(ends[rng.randi() % ends.size()])
	return n.capitalize().replace(" ", "")


static func _syllable(rng: RandomNumberGenerator, first: bool, ends: Array = []) -> String:
	if not ends.is_empty() and rng.randf() < 0.55:
		var e: String = ends[rng.randi() % ends.size()]
		if e.length() >= 2:
			return e
	var o: String = ONSETS[_pick(rng, ONSET_W)]
	if not first and o == "":
		o = "l"
	var v: String = VOWELS[_pick(rng, VOWEL_W)]
	if o == "ts":
		v = "u"
	return o + v


static func _join(root: String, end: String, rng: RandomNumberGenerator) -> String:
	var r := root.to_lower()
	# no three vowels in a row, and no doubled vowel at the seam
	var last := r.substr(r.length() - 1)
	var first := end.substr(0, 1)
	if _vowel(last) and _vowel(first):
		if last == first or _vowel(r.substr(r.length() - 2, 1)):
			r = r.substr(0, r.length() - 1)
	if r.length() + end.length() > 7:
		r = r.substr(0, maxi(2, 7 - end.length()))
		if not _vowel(r.substr(r.length() - 1)) and not _vowel(first):
			r += "a" if rng.randf() < 0.5 else "i"
	return r + end


static func _sounds_right(n: String) -> bool:
	var s := n.to_lower()
	var run := 0
	var cons := 0
	for i in s.length():
		var c := s.substr(i, 1)
		if _vowel(c):
			run += 1
			cons = 0
			if run > 2:
				return false
		else:
			run = 0
			cons += 1
			# two consonants only as a nasal before a consonant, or sh / ts
			if cons > 2:
				return false
			if cons == 2:
				var pair := s.substr(i - 1, 2)
				if not pair in ["sh", "ts"] and not s.substr(i - 1, 1) in ["m", "n"]:
					return false
	# a name ends softly: on a vowel, or (rarely) a nasal
	var tail := s.substr(s.length() - 1)
	if not _vowel(tail) and tail != "n":
		return false
	# no stutters (lala), but the odd doubled syllable of the tongue's emphasis is fine
	for i in s.length() - 3:
		if s.substr(i, 2) == s.substr(i + 2, 2) and s.length() > 4:
			return false
	return true


static func _vowel(c: String) -> bool:
	return c in ["a", "e", "i", "o", "u"]


static func _ends_with_vowel_pair(s: String) -> bool:
	return s.length() >= 2 and _vowel(s.substr(s.length() - 1)) and _vowel(s.substr(s.length() - 2, 1))


static func _pick(rng: RandomNumberGenerator, weights: Array) -> int:
	var total := 0.0
	for w in weights:
		total += float(w)
	var r := rng.randf() * total
	for i in weights.size():
		r -= float(weights[i])
		if r <= 0.0:
			return i
	return weights.size() - 1
