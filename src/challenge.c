// Bot challenges: one human against bots, the same game on every server

#ifdef BOT_SUPPORT

#include "g_local.h"

typedef struct
{
	const char *cvar;
	float value;
} challenge_setting_t;

// update when the challenge settings change
#define TOT_CHALLENGE_VERSION 1

// one human against this many bots
#define TOT_BOT_COUNT 8

static const challenge_setting_t tot_challenge_settings[] =
{
	{ TOT_MODE_VARIABLE, 1 },
	{ FB_CVAR_ENABLED, 1 },
	{ FB_CVAR_SKILL, 20 },
	{ FB_CVAR_EASY_SKILL_MODE, 0 },
	{ FB_CVAR_WEAPON, 2 },
	{ FB_CVAR_HEALTH, 100 },
	{ FB_CVAR_BREAK_ON_DEATH, 1 },
	{ FB_CVAR_ITEM_PICKUP_BONUS, 0 },
	{ FB_CVAR_QUAD_MULTIPLIER, 4 },
	{ FB_CVAR_AUTOADD_LIMIT, 0 },
	{ FB_CVAR_AUTOREMOVE_AT, 0 },
	{ "k_mode", 3 },
	{ "teamplay", 0 },
	{ "maxclients", TOT_BOT_COUNT + 1 },
	{ "k_maxclients", TOT_BOT_COUNT + 1 },
	{ "deathmatch", 4 },
	{ "timelimit", 5 },
	{ "fraglimit", 0 },
	{ "k_overtime", 0 },
	{ "k_pow", 1 },
	{ "k_pow_q", 1 },
	{ "k_pow_p", 1 },
	{ "k_pow_r", 1 },
	{ "k_pow_s", 1 },
	{ "k_pow_pickup", 0 },
	{ "dq", 0 },
	{ "dr", 0 },
	{ "k_spw", 1 },
	{ "k_spawnicide", 0 },
	{ "k_dis", 1 },
	{ "dmm4_invinc_time", -1 },
	{ "k_lock_hdp", 1 },
	{ "k_bzk", 0 },
	{ "k_dmgfrags", 0 },
	{ "k_dmm4_gren_mode", 0 },
	{ "k_killquad", 0 },
	{ "k_noitems", 0 },
	{ "k_yawnmode", 0 },
	{ LGCMODE_VARIABLE, 0 },
	{ "pm_airstep", 0 },
	{ "k_fallbunny", 1 },
	{ "sv_maxspeed", 320 },
};

typedef struct
{
	char *classname;
	int weapon;
} map_weapon_t;

static const map_weapon_t map_weapons[] =
{
	{ "weapon_supershotgun", IT_SUPER_SHOTGUN },
	{ "weapon_nailgun", IT_NAILGUN },
	{ "weapon_supernailgun", IT_SUPER_NAILGUN },
	{ "weapon_rocketlauncher", IT_ROCKET_LAUNCHER },
	{ "weapon_lightning", IT_LIGHTNING },
};

// a weapon is allowed when the map has it, the grenade launcher never
static int tot_disallowed_weapons(void)
{
	int disallowed_weapons = IT_GRENADE_LAUNCHER;
	int i;

	for (i = 0; i < sizeof(map_weapons) / sizeof(map_weapons[0]); i++)
	{
		if (!ez_find(world, map_weapons[i].classname))
		{
			disallowed_weapons |= map_weapons[i].weapon;
		}
	}

	return disallowed_weapons;
}

qbool challenge_enabled(void)
{
	return cvar(CHALLENGE_VARIABLE) != 0;
}

void challenge_apply_settings(void)
{
	int i;

	for (i = 0; i < sizeof(tot_challenge_settings) / sizeof(tot_challenge_settings[0]); i++)
	{
		cvar_fset(tot_challenge_settings[i].cvar, tot_challenge_settings[i].value);
	}

	cvar_fset("k_disallow_weapons", tot_disallowed_weapons());

	// new bots join at the challenge skill
	FrogbotsRemoveAll();
}

// bots to add now: a full set once the humans are alone before a match
int challenge_missing_bots(void)
{
	int bot_count;
	int human_count;

	if (!challenge_enabled() || match_in_progress)
	{
		return 0;
	}

	bot_count = CountBots();
	human_count = CountPlayers() - bot_count;

	if (bot_count || !human_count)
	{
		return 0;
	}

	return min((int)cvar("maxclients") - human_count, TOT_BOT_COUNT);
}

// for demo readers: the line is only in the demo of a valid challenge match
void challenge_match_start(void)
{
	if (!challenge_enabled() || !challenge_is_valid())
	{
		return;
	}

	stuffcmd_flags(world, STUFFCMD_DEMOONLY,
					"//ktx challenge \"\\name\\tot\\version\\%d\\bot_file_crc32\\%s"
					"\\ktx_commit\\%s\"\n",
					TOT_CHALLENGE_VERSION, BotRoutingFileCrc32(), GIT_COMMIT);
}

qbool challenge_is_valid(void)
{
	gedict_t *p;
	int i;

	for (i = 0; i < sizeof(tot_challenge_settings) / sizeof(tot_challenge_settings[0]); i++)
	{
		if (cvar(tot_challenge_settings[i].cvar) != tot_challenge_settings[i].value)
		{
			return false;
		}
	}

	if (cvar("k_disallow_weapons") != tot_disallowed_weapons())
	{
		return false;
	}

	// one human against the bots
	if ((CountBots() != TOT_BOT_COUNT) || (CountPlayers() != TOT_BOT_COUNT + 1))
	{
		return false;
	}

	for (p = world; (p = find_plr(p));)
	{
		// a bot keeps the skill it was added with
		if (p->isBot && (p->fb.skill.skill_level != FrogbotSkillLevel()))
		{
			return false;
		}
	}

	return true;
}

#endif // BOT_SUPPORT
