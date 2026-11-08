#!/usr/bin/env python3
"""Writes the Godot side of the vegetation set from one table: ShaderMaterials (.tres), one scene per
asset (.tscn, the glb instanced with material overrides on its `mesh` node), glb import settings and
game/assets/models/catalog.json.

python3 art/tools/veg_godot.py      (run after the Blender scripts, then `godot --headless --import`)
"""
import json
import os
import re
import struct
import sys

# --only=a,b (after --, under Blender's Python): touch only these assets' catalog entries and leave every other's bounds and every texture's import settings alone
# (the full run re-measures everything, and older entries have drifted from their glbs).
ONLY = [a[7:].split(",") for a in sys.argv if a.startswith("--only=")]
ONLY = ONLY[0] if ONLY else None
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
GAME = os.path.join(ROOT, "game")
TEX = "res://assets/textures/vegetation/"

# ------------------------------------------------------------------ materials
# name: (folder, shader, params). Strings starting with "tex:" are textures in TEX.
LEAF = {"wind_bend": 0.35, "flutter": 0.06}
BARK = {"moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png"}
# Petals are thin and bright: soft wrap lighting, warm translucency, extra sky light.
# (M7: pinker and a little calmer, so blossom crowns read as soft pink, not white cotton, from above.)
BLOSSOM = {"albedo_tex": "tex:leaf_blossom.png", "tint": (1.0, 0.86, 0.9, 1.0),
           "translucency_color": (1.0, 0.86, 0.86, 1.0), "translucency": 1.5, "wrap": 0.65,
           "ambient_strength": 1.35, "card_variation": 0.05, "dry_color": (1.0, 0.9, 0.92, 1.0)}
MATERIALS = {
    # Bloom
    "bark_broadleaf": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf.png", "normal_tex": "tex:bark_broadleaf_n.png", **BARK,
        "moss_amount": 0.55, "tint": (0.92, 0.9, 0.88, 1.0), "wind_bend": LEAF["wind_bend"]}),
    "leaves_broad_a": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_a.png", "tint": (1.0, 1.0, 0.9, 1.0), **LEAF, "deciduous": 1.0,
        "autumn_pick": 0.45}),
    "leaves_broad_b": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_b.png", "tint": (0.95, 0.98, 0.88, 1.0), **LEAF, "deciduous": 1.0,
        "autumn_pick": 0.6}),
    "leaves_blossom": ("bloom", "foliage", {**BLOSSOM, **LEAF, "deciduous": 1.0, "autumn_pick": 0.08}),
    "bark_conifer": ("bloom", "bark", {
        "albedo_tex": "tex:bark_conifer.png", "normal_tex": "tex:bark_conifer_n.png", **BARK,
        "moss_amount": 0.2, "tint": (0.85, 0.8, 0.78, 1.0), "wind_bend": 0.22}),
    "leaves_conifer": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_conifer.png", "translucency_color": (0.45, 0.7, 0.3, 1.0),
        "tint": (0.78, 0.86, 0.72, 1.0), "sheen": 0.03,
        "translucency": 0.6, "wind_bend": 0.22, "flutter": 0.03}),
    "bark_shrub": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf.png", "normal_tex": "tex:bark_broadleaf_n.png", **BARK,
        "tint": (0.8, 0.75, 0.7, 1.0), "wind_bend": 0.12}),
    "leaves_bush": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_bush.png", "wind_bend": 0.12, "flutter": 0.05}),
    "blossom_bush": ("bloom", "foliage", {**BLOSSOM, "wind_bend": 0.12, "flutter": 0.05, "deciduous": 0.7}),
    "grass": ("bloom", "foliage", {
        "albedo_tex": "tex:grass_clump.png", "wind_bend": 0.12, "flutter": 0.02, "alpha_cut": 0.4,
        "tint": (0.72, 0.84, 0.62, 1.0), "translucency": 0.25, "translucency_color": (0.5, 0.62, 0.3, 1.0), "deciduous": 0.45}),  # (rollout: 0.5 of the default lime glowed in low sun)
    "flowers": ("bloom", "foliage", {
        "albedo_tex": "tex:flowers_clump.png", "wind_bend": 0.1, "flutter": 0.02, "alpha_cut": 0.4, "translucency": 0.4, "translucency_color": (0.55, 0.62, 0.34, 1.0)}),
    "fern": ("bloom", "foliage", {
        "albedo_tex": "tex:fern_frond.png", "wind_bend": 0.08, "flutter": 0.03}),
    # Ash
    "bark_petrified": ("ash", "bark", {
        "albedo_tex": "tex:bark_petrified.png", "normal_tex": "tex:bark_petrified_n.png", **BARK,
        "tint": (0.95, 0.95, 0.97, 1.0), "brightness": 1.3, "roughness": 0.95, "wind_bend": 0.0,
        "ash_base": 0.45,
        "vein_glow": 0.6, "hue_variation": 0.05}),
    "crystal": ("ash", "crystal", {
        "fibre_tex": "tex:crystal_surface.png", "fibre_normal": "tex:crystal_surface_n.png"}),
    "ash_mound": ("ash", "rock", {
        "rock_tex": "tex:rock_surface.png", "rock_normal": "tex:rock_surface_n.png",
        "moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png",
        "ash_normal": "tex:ash_dust_n.png", "ash_base": 1.0, "ash_cover": 1.0, "moss_amount": 0.0,
        "baked_strength": 0.0}),
}
# v2 (2026-11-01): new barks, leaves, ground cover, dead flora and rocks.
DEAD = {"moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png", "wind_bend": 0.0, "moss_amount": 0.0}
MATERIALS.update({
    "bark_oak_old": ("bloom", "bark", {
        "albedo_tex": "tex:bark_oak_old.png", "normal_tex": "tex:bark_oak_old_n.png", **BARK,
        "moss_amount": 0.35, "moss_height": 2.0, "tint": (0.95, 0.92, 0.9, 1.0), "normal_strength": 1.3,
        "wind_bend": LEAF["wind_bend"]}),
    "bark_giant": ("bloom", "bark", {
        "albedo_tex": "tex:bark_oak_old.png", "normal_tex": "tex:bark_oak_old_n.png", **BARK,
        "moss_amount": 0.45, "moss_height": 3.0, "tint": (0.92, 0.9, 0.88, 1.0), "normal_strength": 1.5,
        "wind_bend": 0.25}),
    "bark_birch": ("bloom", "bark", {
        "albedo_tex": "tex:bark_birch.png", "normal_tex": "tex:bark_birch_n.png", **BARK,
        "moss_amount": 0.1, "moss_height": 0.6, "tint": (1.0, 1.0, 0.98, 1.0), "roughness": 0.8,
        "hue_variation": 0.04, "wind_bend": 0.4}),
    "bark_olive": ("bloom", "bark", {
        "albedo_tex": "tex:bark_olive.png", "normal_tex": "tex:bark_olive_n.png", **BARK,
        "moss_amount": 0.15, "tint": (0.95, 0.94, 0.92, 1.0), "normal_strength": 1.4, "wind_bend": 0.25}),
    "bark_willow": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf.png", "normal_tex": "tex:bark_broadleaf_n.png", **BARK,
        "moss_amount": 0.5, "tint": (0.85, 0.84, 0.8, 1.0), "wind_bend": 0.45}),
    "leaves_oak_giant": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_a.png", "tint": (0.94, 0.98, 0.84, 1.0), "wind_bend": 0.25,
        "flutter": 0.06, "deciduous": 1.0, "hue_variation": 0.08, "autumn_pick": 0.35}),
    "leaves_willow": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_willow.png", "tint": (1.0, 1.02, 0.9, 1.0), "wind_bend": 0.45,
        "flutter": 0.07, "translucency": 1.7, "translucency_color": (0.7, 0.85, 0.25, 1.0),
        "deciduous": 1.0, "alpha_cut": 0.42, "autumn_pick": 0.85}),
    "leaves_olive": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_olive.png", "tint": (1.1, 1.14, 1.1, 1.0), "wind_bend": 0.25,
        "ambient_strength": 1.3, "wrap": 0.45,
        "flutter": 0.05, "translucency": 0.8, "translucency_color": (0.62, 0.72, 0.42, 1.0),
        "sheen": 0.3, "hue_variation": 0.06, "dry_color": (0.85, 0.85, 0.7, 1.0)}),
    "leaves_birch": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_broad_b.png", "tint": (1.05, 1.1, 0.78, 1.0), "wind_bend": 0.4,
        "flutter": 0.09, "translucency": 1.8, "deciduous": 1.0, "autumn_pick": 0.95}),
    "leaves_broom": ("bloom", "foliage", {
        "albedo_tex": "tex:blossom_broom.png", "wind_bend": 0.14, "flutter": 0.025,  # (wave 2b: at 0.05 the sprays shimmered, 14% of the shrub's pixels changing between real-time frames against 7% for the grass round it; now 7.7%)
        "tint": (0.92, 0.95, 0.78, 1.0),
        "translucency_color": (0.95, 0.8, 0.2, 1.0), "translucency": 1.2, "ambient_strength": 1.2,
        "deciduous": 0.5, "card_variation": 0.06, "dry_color": (0.85, 0.75, 0.4, 1.0)}),
    "reeds": ("bloom", "foliage", {
        "albedo_tex": "tex:reeds_clump.png", "wind_bend": 0.3, "flutter": 0.02, "alpha_cut": 0.4,
        "translucency": 0.9, "deciduous": 0.55, "hue_variation": 0.1, "tint": (0.82, 1.0, 0.68, 1.0),
        "autumn_pick": 0.75}),
    "tallgrass": ("bloom", "foliage", {
        "albedo_tex": "tex:tallgrass_clump.png", "wind_bend": 0.22, "flutter": 0.02, "alpha_cut": 0.38,
        "translucency": 0.9, "deciduous": 0.6, "tint": (0.92, 0.96, 0.82, 1.0), "autumn_pick": 0.8}),
    "wildflowers": ("bloom", "foliage", {
        "albedo_tex": "tex:wildflowers_patch.png", "wind_bend": 0.1, "flutter": 0.02, "alpha_cut": 0.4, "translucency": 0.4, "translucency_color": (0.55, 0.62, 0.34, 1.0),
        "deciduous": 0.35, "card_variation": 0.05, "species_strip": 3, "species_size": 14.0}),  # (wave 2: wildflowers7 is a strip of three one-species clumps: one colour per drift)
    "moss_cushion": ("bloom", "rock", {
        "rock_tex": "tex:moss_surface.png", "rock_normal": "tex:moss_surface_n.png",
        "moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png", "ash_normal": "tex:ash_dust_n.png",
        "moss_amount": 1.0, "baked_strength": 0.0, "tex_scale": 1.4, "edge_wear": 0.0, "roughness": 0.95,
        "tint": (0.9, 1.0, 0.85, 1.0)}),
    # Dead flora
    "bark_charred": ("ash", "bark", {
        # (vegetation rollout, wave 2: charcoal with ash in the cracks, art/tools/veg_bark_charred.py; the texture carries the crevice ash, so the shader's is cut)
        "albedo_tex": "tex:bark_charred2.png", "normal_tex": "tex:bark_charred2_n.png", **DEAD,
        "ash_base": 0.3, "ash_crevice": 0.1, "ash_top": 0.7, "ash_foot": 0.75, "ash_color": (1.85, 1.81, 1.75, 1.0),  # (ash_dust is mid grey: x1.85 sits just under the ash ground beside it; at 2.1 and 0.9 the limbs read as snow at dusk)
        "tint": (1.06, 1.0, 0.92, 1.0), "roughness": 0.93, "brightness": 1.5, "normal_strength": 1.2, "hue_variation": 0.06}),
    "bark_bleached": ("ash", "bark", {
        "albedo_tex": "tex:bark_olive.png", "normal_tex": "tex:bark_olive_n.png", **DEAD,
        "tint": (1.08, 1.06, 1.04, 1.0), "brightness": 1.25, "ash_base": 0.2, "ash_top": 0.5, "ash_foot": 0.7, "roughness": 0.92,
        "normal_strength": 1.3, "hue_variation": 0.06}),
    "twigs_dead": ("ash", "bark", {
        "albedo_tex": "tex:bark_charred2.png", "normal_tex": "tex:bark_charred2_n.png", **DEAD,
        "tint": (1.05, 1.0, 0.94, 1.0), "ash_base": 0.25, "ash_crevice": 0.1, "ash_top": 0.55, "ash_foot": 0.6, "ash_foot_h": 0.3, "ash_color": (1.85, 1.81, 1.75, 1.0), "roughness": 0.95, "hue_variation": 0.1}),
})
# M7 nature (2026-11-03): painted spray atlases , a painted broadleaf bark, and
# painted far-crown masses for the far LODs. Tints keep one calm palette; the far tints match each
# species' near colour (mean of the atlases), so the LOD cross-fade doesn't change the tree's colour.
SPRAY = {"alpha_cut": 0.4, "alpha_edge": 0.1, "wind_bend": 0.35, "flutter": 0.045, "card_variation": 0.08,
         "hue_variation": 0.1}
MATERIALS.update({
    "bark_broadleaf7": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf7.png", "normal_tex": "tex:bark_broadleaf7_n.png", **BARK,
        "moss_amount": 0.45, "moss_height": 1.8, "tint": (0.74, 0.7, 0.68, 1.0), "normal_strength": 1.2,
        "wind_bend": 0.35}),
    "bark_willow7": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf7.png", "normal_tex": "tex:bark_broadleaf7_n.png", **BARK,
        "moss_amount": 0.5, "tint": (0.68, 0.66, 0.62, 1.0), "wind_bend": 0.45}),
    "leaves_oak7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_oak7.png", "tint": (1.12, 1.14, 1.02, 1.0), **SPRAY, "deciduous": 1.0,
        "autumn_pick": 0.45, "translucency_color": (0.55, 0.75, 0.2, 1.0)}),
    "leaves_oak7_far": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_far7.png", "tint": (0.9, 0.94, 0.72, 1.0), **SPRAY, "deciduous": 1.0,
        "autumn_pick": 0.45, "translucency_color": (0.55, 0.75, 0.2, 1.0)}),
    "leaves_giant7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_oak7.png", "tint": (0.8, 0.86, 0.74, 1.0), **SPRAY, "wind_bend": 0.25, "translucency_color": (0.46, 0.64, 0.26, 1.0),  # (wave 2: was (1.05, 1.1, 0.94), the one lime crown left in the village views)
        "deciduous": 1.0, "hue_variation": 0.07, "autumn_pick": 0.35}),
    "leaves_giant7_far": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_far7.png", "tint": (0.65, 0.72, 0.52, 1.0), **SPRAY, "wind_bend": 0.25, "translucency_color": (0.46, 0.64, 0.26, 1.0),  # (wave 2: scaled with the near tint, so the hand-over keeps its colour)
        "deciduous": 1.0, "hue_variation": 0.07, "autumn_pick": 0.35}),
    "leaves_beech7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_birch7.png", "tint": (0.82, 0.92, 0.9, 1.0), **SPRAY, "deciduous": 1.0,
        "autumn_pick": 0.6}),
    "leaves_beech7_far": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_far7.png", "tint": (0.84, 0.9, 0.63, 1.0), **SPRAY, "deciduous": 1.0,  # premium vegetation: darker: at (1.04, 1.09, 0.77) this far mesh popped lime against the near crown at the hand-over
        "autumn_pick": 0.6}),
    "leaves_birch7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_birch7.png", "tint": (0.92, 1.0, 0.9, 1.0), **SPRAY, "wind_bend": 0.4,
        "flutter": 0.07, "translucency": 1.7, "deciduous": 1.0, "autumn_pick": 0.95}),
    "leaves_birch7_far": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_far7.png", "tint": (1.17, 1.18, 0.77, 1.0), **SPRAY, "wind_bend": 0.4,
        "translucency": 1.7, "deciduous": 1.0, "autumn_pick": 0.95}),
    "leaves_blossom7": ("bloom", "foliage", {**BLOSSOM, **SPRAY, "albedo_tex": "tex:leaf_blossom7.png",
        "card_variation": 0.05, "deciduous": 1.0, "autumn_pick": 0.08}),
    # (wave 2b: the far crown has no branches and little self-shadow, so it came in 24% lighter and 25% more saturated than the near
    #  crown at the hand-over, the pinker pop at 170-190 m)
    "leaves_blossom7_far": ("bloom", "foliage", {**BLOSSOM, **SPRAY, "albedo_tex": "tex:leaf_blossom7.png", "tint": (0.76, 0.68, 0.72, 1.0),
        "card_variation": 0.05, "deciduous": 1.0, "autumn_pick": 0.08}),
    "leaves_bush7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_bush7.png", "tint": (1.0, 1.0, 0.95, 1.0), **SPRAY, "wind_bend": 0.12,
        "flutter": 0.04}),
    "blossom_bush7": ("bloom", "foliage", {**BLOSSOM, **SPRAY, "albedo_tex": "tex:leaf_blossom7.png",
        "wind_bend": 0.12, "flutter": 0.04, "deciduous": 0.7}),
    "leaves_conifer7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_conifer7.png", "translucency_color": (0.45, 0.7, 0.3, 1.0),
        "tint": (0.92, 0.96, 0.9, 1.0), **SPRAY, "sheen": 0.03, "translucency": 0.6, "wind_bend": 0.22,
        "flutter": 0.025}),
    "leaves_olive7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_olive7.png", "tint": (0.9, 1.0, 0.85, 1.0), **SPRAY, "wind_bend": 0.25,
        "ambient_strength": 1.2, "wrap": 0.45, "translucency": 0.8,
        "translucency_color": (0.62, 0.72, 0.42, 1.0), "sheen": 0.2, "hue_variation": 0.06,
        "dry_color": (0.85, 0.85, 0.7, 1.0)}),
    "leaves_willow7": ("bloom", "foliage", {
        "albedo_tex": "tex:leaf_willow7.png", "tint": (0.95, 1.0, 0.86, 1.0), **SPRAY, "wind_bend": 0.45,
        "flutter": 0.06, "translucency": 1.7, "translucency_color": (0.7, 0.85, 0.25, 1.0),
        "deciduous": 1.0, "autumn_pick": 0.85}),
})
# Premium pass (2026-11-07): lobed crowns, art/blender/veg_lobed.py and the working notes Cluster cards, an opaque body and a shadow proxy.
PREMIUM = {"alpha_cut": 0.4, "alpha_edge": 0.1, "card_billboard": 0.72, "near_card_normal": 0.3, "calm_begin": 25.0, "calm_end": 110.0, "calm_strength": 0.45, "mip_bias": 0.0, "sheen": 0.0, "flutter_begin": 12.0, "flutter_end": 45.0, "shadow_soften": 0.5, "near_fade_begin": 0.8, "near_fade_end": 2.0,
           "shade_warm": (1.06, 1.04, 0.98, 1.0), "shade_cool": (0.66, 0.84, 0.74, 1.0), "sun_top_tint": (1.06, 1.03, 0.95, 1.0), "ambient_strength": 1.2}
SHADE = {"shade_warm": PREMIUM["shade_warm"], "shade_cool": PREMIUM["shade_cool"], "sun_top_tint": PREMIUM["sun_top_tint"], "ambient_strength": PREMIUM["ambient_strength"]}
# The oak only (wave 1b): the shadow side was multiplied by a blue-green (0.66, 0.84, 0.74) on top of a low projected AO and a weak backlight, so it went near black at dusk
# Wave 2b: the warm, blue-less top tint and shade_warm made the sunlit crown lime-yellow at noon (crown top saturation 0.64 against the meadow's 0.35); neutral now, dusk untouched (shade_cool, ambient, translucency)
OAK_SHADE = {"shade_warm": (1.03, 1.02, 0.98, 1.0), "shade_cool": (0.74, 0.8, 0.66, 1.0), "sun_top_tint": (1.03, 1.03, 1.0, 1.0), "ambient_strength": 1.3}
MATERIALS.update({
    "bark_oak_pa": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf7.png", "normal_tex": "tex:bark_broadleaf7_n.png", **BARK,
        "moss_amount": 0.2, "moss_height": 0.7, "tint": (1.08, 0.96, 0.82, 1.0), "normal_strength": 1.2, "brightness": 1.2,
        "wind_bend": 0.35, "lod_begin": 170.0, "lod_fade": 30.0}),
    "leaves_oak_pa": ("bloom", "foliage", {
        # (wave 1b: brighter and less blue; warm sunlit tops; the shadow side lifted and olive, not blue-green; translucency and wrap raised so the crown holds at dusk)
        "albedo_tex": "tex:cluster_oak.png", "tint": (0.76, 0.84, 0.86, 1.0), **{**PREMIUM, **OAK_SHADE, "shadow_soften": 0.78}, "wind_bend": 0.35, "flutter": 0.035, "lobe_sway": 0.05,
        "card_variation": 0.1, "hue_variation": 0.05, "translucency": 0.7, "translucency_color": (0.46, 0.64, 0.26, 1.0), "wrap": 0.34,
        "deciduous": 1.0, "autumn_pick": 0.45, "lod_begin": 170.0, "lod_fade": 30.0}),
    "blob_oak_pa": ("bloom", "foliage_blob", {
        "albedo_tex": "tex:leafmass_oak.png", "tint": (0.74, 0.8, 0.8, 1.0), "tex_size": 4.0, "body_value": 0.82, "shadow_soften": 0.85, "wind_bend": 0.35, "lobe_sway": 0.05,
        "card_variation": 0.07, "hue_variation": 0.05, "calm_begin": 18.0, "calm_end": 110.0, "translucency": 0.7,
        "translucency_color": (0.46, 0.64, 0.26, 1.0), "wrap": 0.36, "deciduous": 1.0, "autumn_pick": 0.45, "lod_begin": 170.0, "lod_fade": 30.0, **SHADE, **OAK_SHADE}),
    "shadow_oak_pa": ("bloom", "foliage_shadow", {"wind_bend": 0.35, "deciduous": 1.0}),
    "bark_bush_pa": ("bloom", "bark", {
        "albedo_tex": "tex:bark_broadleaf7.png", "normal_tex": "tex:bark_broadleaf7_n.png", **BARK,
        "tint": (0.6, 0.55, 0.5, 1.0), "wind_bend": 0.12, "lod_begin": 95.0, "lod_fade": 16.0}),
    "leaves_bush_pa": ("bloom", "foliage", {
        "albedo_tex": "tex:cluster_bush.png", "tint": (0.96, 0.9, 0.76, 1.0), **{**PREMIUM, "sun_top_tint": (1.05, 1.03, 0.94, 1.0), "shadow_soften": 0.72}, "wind_bend": 0.12, "flutter": 0.012, "lobe_sway": 0.02, "near_card_normal": 0.35, "normal_end": 60.0,
        "card_variation": 0.1, "hue_variation": 0.14, "translucency": 0.4, "translucency_color": (0.5, 0.66, 0.28, 1.0), "wrap": 0.24, "dry_color": (0.62, 0.62, 0.42, 1.0),
        "lod_begin": 95.0, "lod_fade": 16.0}),
    "skirt_bush_pa": ("bloom", "foliage", {  # the meadow's grass round the bush's foot
        "albedo_tex": "tex:grass_clump.png", "wind_bend": 0.12, "flutter": 0.02, "alpha_cut": 0.4, "tint": (0.72, 0.84, 0.62, 1.0), "translucency": 0.5, "deciduous": 0.45,
        "near_fade_begin": 0.8, "near_fade_end": 2.0, "lod_begin": 95.0, "lod_fade": 16.0}),
    "blob_bush_pa": ("bloom", "foliage_blob", {
        "albedo_tex": "tex:leafmass_oak.png", "tint": (0.64, 0.62, 0.5, 1.0), "tex_size": 2.0, "body_value": 0.78, "shadow_soften": 0.6, "wind_bend": 0.12, "lobe_sway": 0.02,
        "card_variation": 0.1, "hue_variation": 0.14, "calm_begin": 18.0, "calm_end": 110.0, "translucency": 0.4, "dry_color": (0.62, 0.62, 0.42, 1.0),
        "translucency_color": (0.5, 0.66, 0.28, 1.0), "wrap": 0.24, "lod_begin": 95.0, "lod_fade": 16.0, **SHADE}),
    "shadow_bush_pa": ("bloom", "foliage_shadow", {"wind_bend": 0.12}),
})
# The rollout (2026-11-08): the same three materials per species, keyed to the grass beside them.
def premium_set(name, atlas, tint, body_tint, bark, sway=0.3, flutter=0.03, lobe_sway=0.04, soften=0.78, translucency=0.45, trans_col=(0.5, 0.7, 0.28, 1.0), wrap=0.24, lod=(170.0, 30.0), body_value=0.82, hue=0.05, card=0.07, leaves=None, tex_size=4.0, blob_tex="tex:leafmass_oak.png"):
    """Leaves, body and shadow materials of a species: bark is given whole."""
    deciduous = {"deciduous": 1.0, "autumn_pick": 0.6}
    common = {"wind_bend": sway, "lobe_sway": lobe_sway, "card_variation": card, "hue_variation": hue, "translucency": translucency, "translucency_color": trans_col, "wrap": wrap, "lod_begin": lod[0], "lod_fade": lod[1], **deciduous, **(leaves or {})}
    MATERIALS.update({
        "bark_" + name: ("bloom", "bark", {**BARK, "wind_bend": sway, "lod_begin": lod[0], "lod_fade": lod[1], **bark}),
        "leaves_" + name: ("bloom", "foliage", {"albedo_tex": f"tex:{atlas}.png", "tint": tint, **{**PREMIUM, "shadow_soften": soften}, "flutter": flutter, **common}),
        "blob_" + name: ("bloom", "foliage_blob", {"albedo_tex": blob_tex, "tint": body_tint, "tex_size": tex_size, "body_value": body_value, "shadow_soften": min(soften + 0.07, 1.0), "calm_begin": 18.0, "calm_end": 110.0, **SHADE, **common}),
        "shadow_" + name: ("bloom", "foliage_shadow", {"wind_bend": sway, "deciduous": common["deciduous"]}),
    })


premium_set("beech_pr", "cluster_beech", (0.9, 0.86, 0.86, 1.0), (0.78, 0.76, 0.74, 1.0), {
    "albedo_tex": "tex:bark_beech.png", "normal_tex": "tex:bark_beech_n.png", "moss_amount": 0.2, "moss_height": 1.0, "tint": (0.92, 0.9, 0.86, 1.0), "normal_strength": 0.8, "brightness": 1.1}, sway=0.32, flutter=0.03)
MATERIALS.update({
    "bark_bushwide_pr": ("bloom", "bark", dict(MATERIALS["bark_bush_pa"][2])),
    "leaves_bushwide_pr": ("bloom", "foliage", {**MATERIALS["leaves_bush_pa"][2], "albedo_tex": "tex:cluster_bushwide.png", "tint": (0.86, 0.84, 0.74, 1.0), "deciduous": 0.7, "hue_variation": 0.1}),
    "flowers_bushwide_pr": ("bloom", "foliage", {**MATERIALS["leaves_bush_pa"][2], "albedo_tex": "tex:cluster_blossom.png", "tint": (0.88, 0.82, 0.84, 1.0), "deciduous": 0.7, "hue_variation": 0.04, "card_variation": 0.2, "translucency": 0.5, "translucency_color": (1.0, 0.82, 0.74, 1.0), "dry_color": (0.86, 0.72, 0.7, 1.0)}),
    "blob_bushwide_pr": ("bloom", "foliage_blob", {**MATERIALS["blob_bush_pa"][2], "tint": (0.64, 0.62, 0.5, 1.0), "deciduous": 0.7}),
    "skirt_bushwide_pr": ("bloom", "foliage", dict(MATERIALS["skirt_bush_pa"][2])),
    "shadow_bushwide_pr": ("bloom", "foliage_shadow", {"wind_bend": 0.12}),
})
ROCK = {"moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png", "ash_normal": "tex:ash_dust_n.png"}
# rock id: (texture, extra params)
ROCKS2 = {
    "rock_sea_stack": ("rock_coastal", {"moss_amount": 0.12, "tex_scale": 0.3, "edge_wear": 0.35}),
    "rock_ledge": ("rock_coastal", {"moss_amount": 0.25, "tex_scale": 0.35, "edge_wear": 0.3}),
    "rock_sea_boulder": ("rock_coastal", {"moss_amount": 0.05, "tex_scale": 0.45, "edge_wear": 0.4,
                                          "roughness": 0.75}),
    "rock_outcrop": ("rock_lichen", {"moss_amount": 0.3, "tex_scale": 0.4, "edge_wear": 0.3}),
    "rock_boulder_moss": ("rock_surface", {"moss_amount": 0.95, "moss_scale": 1.2}),
    "rock_scree": ("rock_lichen", {"moss_amount": 0.15, "tex_scale": 0.9, "baked_strength": 0.0}),
    "rock_pebbles": ("rock_coastal", {"moss_amount": 0.0, "tex_scale": 1.6, "baked_strength": 0.0,
                                      "roughness": 0.7}),
}
for _r, (_t, _extra) in ROCKS2.items():
    _p = {"rock_tex": f"tex:{_t}.png", "rock_normal": f"tex:{_t}_n.png", **ROCK,
          "baked_normal": f"res://assets/models/rocks/{_r}_n.png", "moss_amount": 0.45, **_extra}
    if _p.get("baked_strength") == 0.0:
        del _p["baked_normal"]
    MATERIALS[_r] = ("rocks", "rock", _p)
for _r in ("rock_boulder_round", "rock_boulder_flat", "rock_medium_a", "rock_medium_b", "rock_cliff"):
    # (M8 world: inland stone in warm rock_warm, art/tools/world_textures.py; the retired cliff keeps the old one.)
    _t = "rock_surface" if _r == "rock_cliff" else "rock_warm"
    MATERIALS[_r] = ("rocks", "rock", {
        "rock_tex": f"tex:{_t}.png", "rock_normal": f"tex:{_t}_n.png",
        "moss_tex": "tex:moss_surface.png", "ash_tex": "tex:ash_dust.png",
        "ash_normal": "tex:ash_dust_n.png",
        "baked_normal": f"res://assets/models/rocks/{_r}_n.png", "moss_amount": 0.45})

# ------------------------------------------------------------------ assets
# id: dict(category, materials (per surface), density_hint (instances per m2 inside a patch where
# the asset grows), slope_max_deg, notes). height_m / radius_m in the catalog come from the glb.
ASSETS = {
    "bloom_oak": dict(
        category="bloom", materials=["bark_oak_old", "leaves_broad_a"],
        density_hint=0.014, slope_max_deg=28,
        notes="Big broadleaf with a full, clumped round crown (12.4 m at scale 1). Scale 0.75-1.0, "
              "random yaw, keep upright. The hero tree of a grove."),
    "bloom_beech": dict(
        category="bloom", materials=["bark_broadleaf", "leaves_broad_b"],
        density_hint=0.024, slope_max_deg=30,
        notes="Younger broadleaf, oval crown, fresh light-green leaves. Scale 0.7-1.15. Mix 2:1 "
              "with the oak in groves."),
    "bloom_blossom": dict(
        category="bloom", materials=["bark_broadleaf", "leaves_blossom", "leaves_broad_b"],
        density_hint=0.006, slope_max_deg=25,
        notes="Fruit tree in pale blossom, low wide crown. An accent: sprinkle sparsely. Scale 0.85-1.15."),
    "bloom_cypress": dict(
        category="bloom", materials=["bark_conifer", "leaves_conifer"],
        density_hint=0.015, slope_max_deg=32,
        notes="Italian cypress column. Lovely in small groups and rows. Scale 0.75-1.2, keep upright."),
    "bloom_thuja": dict(
        category="bloom", materials=["bark_conifer", "leaves_conifer"],
        density_hint=0.02, slope_max_deg=35,
        notes="Slender conical thuja / juniper. Good on slopes and higher ground. Scale 0.7-1.2."),
    "bloom_bush_round": dict(
        category="bloom", materials=["bark_shrub", "leaves_bush"],
        density_hint=0.06, slope_max_deg=38,
        notes="Rounded evergreen shrub. Cluster around trees and at forest edges. Scale 0.6-1.4."),
    "bloom_bush_wide": dict(
        category="bloom", materials=["bark_shrub", "leaves_bush", "blossom_bush"], density_hint=0.04, slope_max_deg=35,
        notes="Low spreading flowering shrub. Scale 0.6-1.3, may tilt up to 10 deg with the slope."),
    "bloom_grass": dict(
        category="bloom", materials=["grass"], density_hint=0.9,
        slope_max_deg=45,
        notes="Meadow grass tuft. Dense MultiMesh carpet, aligned to the ground normal. Scale 0.6-1.4."),
    "bloom_flowers": dict(
        category="bloom", materials=["flowers"], density_hint=0.7,
        slope_max_deg=40,
        notes="Wildflower clump (daisies, buttercups, cornflowers). Mix into the grass in patches."),
    "bloom_ferns": dict(
        category="bloom", materials=["fern"], density_hint=0.2,
        slope_max_deg=40,
        notes="Fern crown. Under and around trees, in shaded and moist spots. Scale 0.6-1.3."),
    # Ash
    "ash_stilled_tall": dict(
        category="ash", materials=["bark_charred"],
        density_hint=0.01, slope_max_deg=30,
        notes="Tall burnt dead tree, arms raised, a thick trunk with three strong limbs, most ends snapped. No wind. "
              "Scale 0.8-1.2, may lean up to 8 deg."),
    "ash_stilled_gnarled": dict(
        category="ash", materials=["bark_charred"],
        density_hint=0.008, slope_max_deg=30,
        notes="Low twisted burnt tree with long spreading arms, one broken limb hanging. Scale 0.8-1.2."),
    "ash_stilled_snag": dict(
        category="ash", materials=["bark_charred"],
        density_hint=0.015, slope_max_deg=35,
        notes="Thick burnt trunk snapped into a long splinter, two broken stubs, roots in the ash. Scale 0.7-1.3."),
    "ash_crystal_spire": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.004, slope_max_deg=30,
        notes="Tall selenite spire with satellites, out of an ash mound. A landmark: sparse. "
              "Scale 0.7-1.4, can tilt up to 15 deg."),
    "ash_crystal_cluster": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.01, slope_max_deg=35,
        notes="Fan of crystal blades out of an ash mound. Scale 0.6-1.3."),
    "ash_crystal_small": dict(
        category="ash", materials=["crystal", "ash_mound"],
        density_hint=0.05, slope_max_deg=40,
        notes="Small crystal tuft; scatter generously across the ash. Scale 0.5-1.5."),
    # Rocks
    "rock_boulder_round": dict(
        category="rock", materials=["rock_boulder_round"],
        density_hint=0.01, slope_max_deg=40,
        notes="Large split block with a tall corner and an overhanging brow (its lowest ~0.4 m is below the origin, so it sits into slopes). "
              "Any yaw, may tilt freely. Scale 0.8-1.5."),
    "rock_boulder_flat": dict(
        category="rock", materials=["rock_boulder_flat"],
        density_hint=0.01, slope_max_deg=40,
        notes="Large flat-topped boulder with faint layering. Scale 0.8-1.5. Align to the slope."),
    "rock_medium_a": dict(
        category="rock", materials=["rock_medium_a"],
        density_hint=0.05, slope_max_deg=50,
        notes="Medium rock. Scatter in groups around boulders and cliffs. Scale 0.4-1.6."),
    "rock_medium_b": dict(
        category="rock", materials=["rock_medium_b"],
        density_hint=0.05, slope_max_deg=50,
        notes="Medium rock, more upright. Scale 0.4-1.6, any rotation."),
    # --- v2 (2026-11-01) ---
    "bloom_oak_giant": dict(
        category="bloom", materials=["bark_giant", "leaves_oak_giant"],
        density_hint=0.0006, slope_max_deg=18,
        notes="Ancient landmark oak, ~19 m tall and ~26 m across, huge roots. Very rare: a few per "
              "oasis, on flat, long-living ground. Scale 0.85-1.1, keep upright."),
    "bloom_willow": dict(
        category="bloom", materials=["bark_willow", "leaves_willow"],
        density_hint=0.035, slope_max_deg=20,
        notes="Weeping willow with swaying curtains. By rivers, lakes and damp hollows. Scale 0.8-1.15."),
    "bloom_olive": dict(
        category="bloom", materials=["bark_olive", "leaves_olive"],
        density_hint=0.018, slope_max_deg=34,
        notes="Gnarled olive-like hill tree, three twisted stems, silvery crown. Dry, higher ground and "
              "hillsides. Scale 0.8-1.25."),
    "bloom_birch": dict(
        category="bloom", materials=["bark_birch", "leaves_birch"],
        density_hint=0.008, slope_max_deg=32,
        notes="Clump of three white birches. The pioneer: first trees on newly living ground. "
              "Scale 0.8-1.15."),
    "bloom_broom": dict(
        category="bloom", materials=["bark_shrub", "leaves_broom"], density_hint=0.03, slope_max_deg=38,
        notes="Golden flowering broom shrub. Dry sunny slopes and hill flanks. Scale 0.7-1.3."),
    "bloom_reeds": dict(
        category="bloom", materials=["reeds"], density_hint=0.5, slope_max_deg=14,
        notes="Reeds and cattails at the water's edge (rivers, lakes, damp hollows). Scale 0.7-1.3."),
    "bloom_tallgrass": dict(
        category="bloom", materials=["tallgrass"], density_hint=0.7, slope_max_deg=38,
        notes="Tall seeding grass in drifts across open meadows. Scale 0.7-1.3."),
    "bloom_wildflowers": dict(
        category="bloom", materials=["wildflowers"], density_hint=0.9, slope_max_deg=30,
        notes="Colourful wildflower patch (poppies, cornflowers, daisies). Grows in drifts. Scale 0.7-1.3."),
    "bloom_moss": dict(
        category="bloom", materials=["moss_cushion"], density_hint=0.08, slope_max_deg=40,
        notes="Moss cushions on damp, shaded forest floor. Scale 0.6-1.5."),
    "ash_stump_charred": dict(
        category="ash", materials=["bark_charred"], density_hint=0.005, slope_max_deg=32,
        notes="Charred stump with roots: what fire and the fall left. Ash plains, the blight's edge. "
              "Scale 0.7-1.3."),
    "ash_snag_bleached": dict(
        category="ash", materials=["bark_bleached"], density_hint=0.004, slope_max_deg=30,
        notes="Tall sun-bleached dead tree, silver deadwood, snapped limbs. Deep ash. Scale 0.8-1.2."),
    "ash_shrub_dead": dict(
        category="ash", materials=["twigs_dead"], density_hint=0.008, slope_max_deg=40,
        notes="Dead twiggy shrub. Scattered over the ash and the blight's edge. Scale 0.6-1.4."),
    "ash_log_fallen": dict(
        category="ash", materials=["bark_charred"], density_hint=0.004, slope_max_deg=18,
        notes="Fallen charred log with a snapped end. Flat ash ground. Scale 0.8-1.2."),
    "ash_crystal_geode": dict(
        category="ash", materials=["crystal", "ash_mound"], density_hint=0.007, slope_max_deg=30,
        notes="Split ash-crusted boulder with crystals inside. Crystal fields. Scale 0.8-1.3."),
    "ash_crystal_toppled": dict(
        category="ash", materials=["crystal", "ash_mound"], density_hint=0.006, slope_max_deg=25,
        notes="A fallen crystal spire lying broken in the ash. Crystal fields. Scale 0.8-1.2."),
    "ash_crystal_crown": dict(
        category="ash", materials=["crystal", "ash_mound"], density_hint=0.008, slope_max_deg=30,
        notes="Ring of outward-leaning crystal blades around a sunken crater. Scale 0.7-1.3."),
    "rock_sea_stack": dict(
        category="rock", materials=["rock_sea_stack"], density_hint=0.004, slope_max_deg=70,
        notes="Sea stack with a wave-cut notch. Stands in the shallows off steep coasts. Scale 0.7-1.4."),
    "rock_ledge": dict(
        category="rock", materials=["rock_ledge"], density_hint=0.0025, slope_max_deg=65,
        notes="Layered rock shelf. Steep coasts and cliff faces. Scale 0.7-1.5."),
    "rock_sea_boulder": dict(
        category="rock", materials=["rock_sea_boulder"], density_hint=0.007, slope_max_deg=35,
        notes="Smooth sea-worn boulder with honeycomb pits. Shores and beaches. Scale 0.6-1.5."),
    "rock_outcrop": dict(
        category="rock", materials=["rock_outcrop"], density_hint=0.008, slope_max_deg=32,
        notes="One long low dipping sheet of bedrock rising out of hills and ridges, its dip slope on the front (+Z), its low end and back buried. Lies along the slope (Scatter's downhill, lies). Scale 0.7-1.5."),
    "rock_boulder_moss": dict(
        category="rock", materials=["rock_boulder_moss"], density_hint=0.012, slope_max_deg=35,
        notes="Mossy forest boulder. Under trees on living ground. Scale 0.6-1.4."),
    "rock_scree": dict(
        category="rock", materials=["rock_scree"], density_hint=0.02, slope_max_deg=38,
        notes="Patch of angular scree. Gathers at the feet of steep slopes and cliffs. Scale 0.7-1.4."),
    "rock_pebbles": dict(
        category="rock", materials=["rock_pebbles"], density_hint=0.02, slope_max_deg=25,
        notes="Patch of rounded pebbles. Shores, river banks and lake edges. Scale 0.7-1.4."),
    "rock_cliff": dict(
        category="rock", materials=["rock_cliff"],
        density_hint=0.003, slope_max_deg=60,
        notes="Cliff chunk with horizontal strata. Use on steep slopes and ridges, partly buried; "
              "scale 0.7-1.8 (non-uniform Y 0.8-1.3 is fine)."),
}


# M7 nature: the rebuilt trees and bushes take the spray materials (far LODs: far_materials per slot).
for _id, _mats, _far in (
        ("bloom_oak", ["bark_oak_pa", "leaves_oak_pa", "blob_oak_pa"], {"shadow": "shadow_oak_pa"}),  # premium pass
        ("bloom_oak_giant", ["bark_giant", "leaves_giant7"], {"leaves_far": "leaves_giant7_far"}),
        ("bloom_beech", ["bark_broadleaf7", "leaves_beech7"], {"leaves_far": "leaves_beech7_far"}),  # (kept: the new beech on the oak's recipe was a smooth balloon beside this one; see the working notes)
        ("bloom_birch", ["bark_birch", "leaves_birch7"], {"leaves_far": "leaves_birch7_far"}),  # (kept: every lobed birch read as cloud-pruned pads; see the working notes)
        ("bloom_blossom", ["bark_broadleaf7", "leaves_blossom7", "leaves_beech7"], {"blossom": "leaves_blossom7_far"}),  # (kept: the lobed one read as salmon cauliflower beside this delicate crown)
        ("bloom_cypress", ["bark_conifer", "leaves_conifer7"], {}),
        ("bloom_thuja", ["bark_conifer", "leaves_conifer7"], {}),
        ("bloom_olive", ["bark_olive", "leaves_olive7"], {}),  # (kept: the lobed olive lost to the old crown's gnarled limbs and silver sprays)
        ("bloom_willow", ["bark_willow7", "leaves_willow7"], {}),
        ("bloom_bush_round", ["bark_bush_pa", "leaves_bush_pa", "blob_bush_pa", "skirt_bush_pa"], {"shadow": "shadow_bush_pa"}),  # premium pass
        ("bloom_bush_wide", ["bark_bushwide_pr", "leaves_bushwide_pr", "blob_bushwide_pr", "skirt_bushwide_pr", "flowers_bushwide_pr"], {"shadow": "shadow_bushwide_pr"})):  # rollout
    ASSETS[_id]["materials"] = _mats
    if _far:
        ASSETS[_id]["far_materials"] = _far


CUTOUT_TEXTURES_M7 = set()

# M7 nature: scree and broken rock on steep slopes (catalog aliases: same scenes, other ecology in Scatter).
ASSETS["rock_scree_slope"] = dict(
    category="rock", alias="rock_scree", materials=["rock_scree"], density_hint=0.012, slope_max_deg=48,
    notes="Scree on steep slopes (the rock_scree patch, laid along 24-48 degree hillsides). Scale 0.8-1.5.")
ASSETS["rock_shards_slope"] = dict(
    category="rock", alias="rock_medium_b", materials=["rock_medium_b"], density_hint=0.006, slope_max_deg=55,
    notes="Broken rock jutting from steep slopes (rock_medium_b). Scale 0.5-1.3.")


# M7 nature: painted meadow ground cover , where the textures exist.
for _mat, _tex in (("wildflowers", "wildflowers7"), ("tallgrass", "tallgrass7"), ("flowers", "flowers7"),
                   ("fern", "fern7"), ("reeds", "reeds7"), ("grass", "grass7"), ("leaves_broom", "broom7")):
    if os.path.exists(os.path.join(GAME, "assets", "textures", "vegetation", _tex + ".png")):
        MATERIALS[_mat][2]["albedo_tex"] = f"tex:{_tex}.png"
        MATERIALS[_mat][2].pop("tint", None) if _mat in ("tallgrass", "reeds", "grass", "leaves_broom") else None
        CUTOUT_TEXTURES_M7.add(_tex)


def coverage():
    """Per-mip alpha multipliers measured by veg_process.py (texture name -> list)."""
    path = os.path.join(GAME, "assets", "textures", "vegetation", "coverage.json")
    return json.load(open(path)) if os.path.exists(path) else {}


def fmt(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(float(v)) if isinstance(v, float) else str(v)
    if isinstance(v, tuple) and len(v) == 4:
        return "Color(%s)" % ", ".join(fmt(float(x)) for x in v)
    if isinstance(v, tuple) and len(v) == 3:
        return "Vector3(%s)" % ", ".join(fmt(float(x)) for x in v)
    if isinstance(v, list):
        return "PackedFloat32Array(%s)" % ", ".join(repr(float(x)) for x in v)
    raise ValueError(v)


# premium stone: these rocks have their own hand-set materials (baked mask, ochre stain, art/blender/rocks_premium.py): never overwritten from this table
KEEP_MATERIALS = ("rock_boulder_round", "rock_outcrop")


def write_material(name, folder, shader, params, cov=None):
    if name in KEEP_MATERIALS:
        return f"res://assets/models/{folder}/materials/{name}.tres"
    tex = params.get("albedo_tex", "")
    if shader == "foliage" and cov and tex.startswith("tex:") and tex[4:-4] in cov:
        params = dict(params, alpha_mip_scale=cov[tex[4:-4]])
    ext = [("Shader", f"res://shaders/{shader}.gdshader")]
    lines = []
    for k, v in params.items():
        if isinstance(v, str):
            ext.append(("Texture2D", TEX + v[4:] if v.startswith("tex:") else v))
            lines.append(f'shader_parameter/{k} = ExtResource("{len(ext)}")')
        else:
            lines.append(f"shader_parameter/{k} = {fmt(v)}")
    out = [f'[gd_resource type="ShaderMaterial" load_steps={len(ext) + 1} format=3]', ""]
    for i, (t, p) in enumerate(ext, 1):
        out.append(f'[ext_resource type="{t}" path="{p}" id="{i}"]')
    out += ["", "[resource]", 'shader = ExtResource("1")'] + lines + [""]
    path = os.path.join(GAME, "assets", "models", folder, "materials", name + ".tres")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(out))
    return f"res://assets/models/{folder}/materials/{name}.tres"


def glb_surfaces(path):
    """Material slots used by the glb's mesh, in surface order (far LODs may drop some)."""
    with open(path, "rb") as f:
        data = f.read()
    length = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20:20 + length])
    return [gltf["materials"][p["material"]]["name"] for p in gltf["meshes"][0]["primitives"]]


def write_scene(asset_id, a, mat_paths, glb_id=None):
    cat = {"rock": "rocks"}.get(a["category"], a["category"])
    glb_id = glb_id or asset_id
    glb = f"res://assets/models/{cat}/{glb_id}.glb"
    if glb_id != asset_id:
        # A far LOD: keep the materials of the surfaces it still has (its slots are named like the
        # near mesh's, in the same order).
        near = glb_surfaces(os.path.join(GAME, "assets", "models", cat, asset_id + ".glb"))
        far = glb_surfaces(os.path.join(GAME, "assets", "models", cat, glb_id + ".glb"))
        fm = a.get("far_materials", {})
        a = dict(a, materials=[fm[m] if m in fm else a["materials"][near.index(m)] for m in far])
    out = [f'[gd_scene load_steps={len(a["materials"]) + 2} format=3]', "",
           f'[ext_resource type="PackedScene" path="{glb}" id="1"]']
    for i, m in enumerate(a["materials"], 2):
        out.append(f'[ext_resource type="Material" path="{mat_paths[m]}" id="{i}"]')
    out += ["", f'[node name="{glb_id}" instance=ExtResource("1")]', "",
            '[node name="mesh" parent="." index="0"]']
    for i, m in enumerate(a["materials"]):
        out.append(f'surface_material_override/{i} = ExtResource("{i + 2}")')
    out.append("")
    path = os.path.join(GAME, "assets", "models", cat, glb_id + ".tscn")
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(out))
    import_settings(os.path.join(GAME, "assets", "models", cat, glb_id + ".glb"), a)
    return f"res://assets/models/{cat}/{glb_id}.tscn"


def import_settings(glb_path, a):
    """No auto-LOD or shadow meshes for card foliage (decimating alpha cards ruins them)."""
    imp = glb_path + ".import"
    if not os.path.exists(imp):
        return
    s = open(imp).read()
    lods = "true" if a["category"] == "rock" else "false"
    s = re.sub(r"meshes/generate_lods=\w+", f"meshes/generate_lods={lods}", s)
    s = re.sub(r"meshes/create_shadow_meshes=\w+", "meshes/create_shadow_meshes=false", s)
    s = re.sub(r"meshes/light_baking=\d+", "meshes/light_baking=0", s)
    with open(imp, "w", newline="\n") as f:
        f.write(s)


def texture_settings():
    """3D textures: VRAM compressed with mipmaps (BC3 / ETC2 / ASTC), normal maps as RG."""
    files = []
    for sub in ("textures/vegetation", "models/rocks"):
        d = os.path.join(GAME, "assets", sub)
        files += [os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".png.import")]
    for path in files:
        f = os.path.basename(path)
        s = open(path).read()
        normal = f.endswith("_n.png.import")
        cutout = f.split(".")[0] in CUTOUT_TEXTURES | CUTOUT_TEXTURES_M7
        sets = {
            "compress/mode": "2",
            "compress/high_quality": "false",
            "compress/normal_map": "1" if normal else "2",
            "mipmaps/generate": "true",
            "detect_3d/compress_to": "0",
        }
        for k, v in sets.items():
            s = re.sub(rf"^{re.escape(k)}=.*$", f"{k}={v}", s, flags=re.M)
        with open(path, "w", newline="\n") as fh:
            fh.write(s)


CUTOUT_TEXTURES = {"cluster_oak", "cluster_bush", "cluster_beech", "cluster_blossom", "cluster_bushwide", "leaf_oak7", "leaf_birch7", "leaf_bush7", "leaf_conifer7", "leaf_olive7", "leaf_blossom7",
                   "leaf_far7", "leaf_willow7", "grass_blades7", "leaf_broad_a", "leaf_broad_b", "leaf_blossom", "leaf_conifer", "leaf_bush",
                   "grass_clump", "flowers_clump", "fern_frond", "leaf_willow", "leaf_olive",
                   "blossom_broom", "reeds_clump", "tallgrass_clump", "wildflowers_patch"}


def glb_bounds(path):
    """(height, horizontal radius) from the POSITION accessor bounds of a glb (Y-up, origin at base)."""
    with open(path, "rb") as f:
        data = f.read()
    length = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20:20 + length])
    lo, hi = [1e9] * 3, [-1e9] * 3
    for mesh in gltf["meshes"]:
        for prim in mesh["primitives"]:
            acc = gltf["accessors"][prim["attributes"]["POSITION"]]
            lo = [min(a, b) for a, b in zip(lo, acc["min"])]
            hi = [max(a, b) for a, b in zip(hi, acc["max"])]
    radius = max(abs(lo[0]), abs(hi[0]), abs(lo[2]), abs(hi[2]))
    return round(hi[1], 2), round(radius, 2)


def main():
    if not ONLY:
        texture_settings()
    cov = coverage()
    mat_paths = {n: write_material(n, *spec, cov=cov) for n, spec in MATERIALS.items()}
    catalog = []
    for asset_id, a in ASSETS.items():
        cat = {"rock": "rocks"}.get(a["category"], a["category"])
        src_id = a.get("alias", asset_id)
        glb = os.path.join(GAME, "assets", "models", cat, src_id + ".glb")
        if not os.path.exists(glb):
            print(f"skipping {asset_id}: no glb yet")
            continue
        scene = f"res://assets/models/{cat}/{src_id}.tscn" if "alias" in a else write_scene(asset_id, a, mat_paths)
        height, radius = glb_bounds(glb)
        entry = {
            "id": asset_id, "scene": scene, "category": a["category"], "height_m": height,
            "radius_m": radius, "density_hint": a["density_hint"],
            "slope_max_deg": a["slope_max_deg"], "notes": a["notes"]}
        # Optional far LOD (<id>_far.glb, same materials): Scatter draws it beyond the near range.
        if "alias" not in a and os.path.exists(os.path.join(GAME, "assets", "models", cat, asset_id + "_far.glb")):
            entry["far_scene"] = write_scene(asset_id, a, mat_paths, glb_id=asset_id + "_far")
        # Premium pass: an opaque shadow proxy (<id>_shadow.glb), drawn in the shadow passes only; the cards cast nothing.
        if "alias" not in a and os.path.exists(os.path.join(GAME, "assets", "models", cat, asset_id + "_shadow.glb")):
            entry["shadow_scene"] = write_scene(asset_id, a, mat_paths, glb_id=asset_id + "_shadow")
        catalog.append(entry)
    # M7 nature: the grass field's clumps (not catalog kinds; GrassField loads them) need the same
    # import settings (no auto-LODs: a decimated blade is a broken blade).
    for g in ("bloom_grass_blades", "bloom_grass_blades_far"):
        import_settings(os.path.join(GAME, "assets", "models", "bloom", g + ".glb"), {"category": "bloom"})
    if ONLY:
        fresh = {e["id"]: e for e in catalog}
        with open(os.path.join(GAME, "assets", "models", "catalog.json")) as f:
            catalog = [fresh[e["id"]] if e["id"] in ONLY else e for e in json.load(f)]
    with open(os.path.join(GAME, "assets", "models", "catalog.json"), "w", newline="\n") as f:
        json.dump(catalog, f, indent=2)
        f.write("\n")
    print(f"{len(mat_paths)} materials, {len(catalog)} assets")


if __name__ == "__main__":
    main()
