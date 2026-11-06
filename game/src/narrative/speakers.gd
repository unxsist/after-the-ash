extends RefCounted
## Who can speak: the fallen god's echo and the Bloom villagers who matter (the plan of milestone 5).
## Dialogue keeps a copy of ALL as its registry, so a mission can rename or add speakers at runtime
## (Dialogue.register_speaker / set_speaker_name).
##
## Per speaker: `name` (the name plate), `style` (GameUI.say: &"echo" | &"villager" | &"system"), `voice`
## (a voice pool in assets/audio/voices/voices.json; &"villager" picks the women's or men's pool at random,
## &"" = silent) and `portrait` (the file name in PORTRAITS, made by the HUD part).
##
## The voices (ElevenLabs, see art/audio/voices.py and voices_echo.py):
##   echo      Milestone 7: Alma, "Mystical Serenity", speaking the Old Tongue (invented, like the Bloom tongue
##             but older and more sung) over a faint shimmer of the M5 crystal chimes and a little reverb
##             (art/audio/voices_echo_tongue.py); the M5 chimes alone are the fallback
##   keeper    Maria Moody, "Grandmotherly Storykeeper": an old woman, kind and wise
##   elder     Spuds Oxley, "Grandpa": a warm baritone, grumbly when he likes
##   child     Candy, "Young and Sweet": a bright, giggly girl
##   gatherer  Jessica, "Playful, Bright, Warm": a lively young woman
##   villager_f / villager_m   Matilda / Chris: everyone else, for barks
##   nahla     M8: a wanderer of the Tide, speaking the Tide tongue (the Bloom tongue's sea-going cousin, also
##             from the Old Tongue) in a voice of her own (art/audio/voices_tide.py)
##   liora     the heroine (the player): silent, for a line of hers shown in the dialogue box
## All villagers speak the made-up Bloom tongue (eleven_v4 with a Finnish accent); the text on screen is
## what they mean. Its one real word is her name, Liora ("my light"): some clips say it, and play when a
## line does. The villagers call her Liora; the echo calls her "little flame", and her name only when it
## matters (once, at the awakening).

const PORTRAITS := "res://assets/ui/portraits/"

const ALL := {
	&"echo": {"name": "The Echo", "style": &"echo", "voice": &"echo", "portrait": "echo"},
	&"keeper": {"name": "Keeper Ilu", "style": &"villager", "voice": &"keeper", "portrait": "keeper"},
	&"elder": {"name": "Elder Oru", "style": &"villager", "voice": &"elder", "portrait": "elder"},
	&"child": {"name": "Mimi", "style": &"villager", "voice": &"child", "portrait": "child"},
	&"gatherer": {"name": "Sela", "style": &"villager", "voice": &"gatherer", "portrait": "gatherer"},
	# M8, Mission 2: a wanderer of the Tide tribe (a new voice speaking the Tide tongue, art/audio/voices_tide.py).
	&"nahla": {"name": "Nahla", "style": &"villager", "voice": &"nahla", "portrait": "nahla"},
	&"villager": {"name": "Villager", "style": &"villager", "voice": &"villager", "portrait": ""},
	&"villager_f": {"name": "Villager", "style": &"villager", "voice": &"villager_f", "portrait": ""},
	&"villager_m": {"name": "Villager", "style": &"villager", "voice": &"villager_m", "portrait": ""},
	&"liora": {"name": "Liora", "style": &"villager", "voice": &"", "portrait": "liora"},
	&"system": {"name": "", "style": &"system", "voice": &"", "portrait": ""},
}
