/*
 * The weapon definitions. The server does not send these, so keep them in step
 * with its weapon code.
 *
 * Each weapon is an animation state machine. The server tells us which state is
 * scheduled next (client_thinkindex) and when it runs (client_nextthink); we
 * walk the same graph from there.
 *
 *   frame  >= 0  set the view model to this frame
 *          <  0  advance the frame, wrapping back to 1 after |frame|
 *   len          how long the state lasts, in seconds; 0 means it terminates
 *   next         state entered when this one expires
 *   alt          state entered when a BRANCH state sees +attack released
 *
 * What depends on the server's configuration is not in the table: the
 * accessors below apply it from the prediction flags the server sends.
 *
 * Every member of every row is written out, the empty ones too. fteqcc leaves
 * a member that a designated initialiser omits holding whatever was in that
 * memory, and gives no warning.
 *
 * Reading the table is not cheap. Version 6 bytecode has no arrays, so fteqcc
 * turns each read of a member into a call of a function that searches for its
 * slot among all the table has, some thirty statements a time, and a copy of a
 * whole anim_t into one such call for every float in it. So read the members
 * that are needed, one at a time and once the cheaper tests have passed, and
 * tell the weapons apart by their index, which costs no read.
 */

/*
 * The server's weapon_index, which says what the player has in hand; see
 * W_SetCurrentAmmo() in its weapons.c. The rows of the table are in this order.
 */
enum
{
	WEAPON_NONE,
	WEAPON_AXE,
	WEAPON_SHOTGUN,
	WEAPON_SUPER_SHOTGUN,
	WEAPON_NAILGUN,
	WEAPON_SUPER_NAILGUN,
	WEAPON_GRENADE_LAUNCHER,
	WEAPON_ROCKET_LAUNCHER,
	WEAPON_LIGHTNING,
	WEAPON_HOOK,
	WEAPON_COUNT
};

/*
 * Which ammo pool a weapon draws on. AMMO_NONE indexes a slot the server never
 * writes, so the axe's requirement of none is satisfied by the same test as
 * everything else.
 */
enum
{
	AMMO_NONE,
	AMMO_SHELLS,
	AMMO_NAILS,
	AMMO_ROCKETS,
	AMMO_CELLS,
	AMMO_COUNT
};

typedef struct
{
	float	frame;
	float	flags;
	string	sound;
	string	sound2;
	string	proj_model;
	vector	proj_vel;		// right, forward, up
	vector	proj_off;		// right, forward, world up
	float	next;
	float	alt;
	float	len;
} anim_t;

typedef struct
{
	string	model;
	float	attack_time;
	float	impulse;
	float	itemflag;
	float	ammo;		// the pool a shot draws from
	float	ammo_min;	// ... and how much it needs to be selectable
	float	anim_count;
	anim_t	anim[9];
} weapon_t;

/*
 * Indexed by the server's weapon_index. Slot 0 is "no weapon", which is never
 * predicted, so it is left empty.
 */
weapon_t weapons[WEAPON_COUNT] =
{
	// 0: unused
	{ "", 0, 0, 0, AMMO_NONE, 0, 0, { } },

	// 1: axe. Two interchangeable swing chains, frames 1-4 and 5-8; which one
	// runs is picked by a deterministic hash of the fire time (WeaponState_AxeEntry).
	{
		"progs/v_axe.mdl", 0.5, 1, IT_AXE, AMMO_NONE, 0, 9,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ 1, ANIM_SOUND, "weapons/ax1.wav", "", "", '0 0 0', '0 0 0', 2, 0, 0.1 },
			{ 2, 0, "", "", "", '0 0 0', '0 0 0', 3, 0, 0.1 },
			{ 3, 0, "", "", "", '0 0 0', '0 0 0', 4, 0, 0.1 },
			{ 4, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 },
			{ 5, ANIM_SOUND, "weapons/ax1.wav", "", "", '0 0 0', '0 0 0', 6, 0, 0.1 },
			{ 6, 0, "", "", "", '0 0 0', '0 0 0', 7, 0, 0.1 },
			{ 7, 0, "", "", "", '0 0 0', '0 0 0', 8, 0, 0.1 },
			{ 8, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 }
		}
	},

	// 2: shotgun
	{
		"progs/v_shot.mdl", 0.5, 2, IT_SHOTGUN, AMMO_SHELLS, 1, 7,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ 1, ANIM_SOUND, "weapons/guncock.wav", "", "", '0 0 0', '0 0 0', 2, 0, 0.1 },
			{ 2, 0, "", "", "", '0 0 0', '0 0 0', 3, 0, 0.1 },
			{ 3, 0, "", "", "", '0 0 0', '0 0 0', 4, 0, 0.1 },
			{ 4, 0, "", "", "", '0 0 0', '0 0 0', 5, 0, 0.1 },
			{ 5, 0, "", "", "", '0 0 0', '0 0 0', 6, 0, 0.1 },
			{ 6, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 }
		}
	},

	// 3: super shotgun. Refire is 0.8 under yawn mode, see Weapon_AttackTime.
	{
		"progs/v_shot2.mdl", 0.7, 3, IT_SUPER_SHOTGUN, AMMO_SHELLS, 2, 7,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ 1, ANIM_SOUND, "weapons/shotgn2.wav", "", "", '0 0 0', '0 0 0', 2, 0, 0.1 },
			{ 2, 0, "", "", "", '0 0 0', '0 0 0', 3, 0, 0.1 },
			{ 3, 0, "", "", "", '0 0 0', '0 0 0', 4, 0, 0.1 },
			{ 4, 0, "", "", "", '0 0 0', '0 0 0', 5, 0, 0.1 },
			{ 5, 0, "", "", "", '0 0 0', '0 0 0', 6, 0, 0.1 },
			{ 6, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 }
		}
	},

	// 4: nailgun. States 1 and 2 alternate, offsetting the muzzle left and
	// right. Under yawn mode the offset is dropped and nails fly faster.
	{
		"progs/v_nail.mdl", 0.2, 4, IT_NAILGUN, AMMO_NAILS, 1, 3,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ -8, ANIM_SOUND | ANIM_PROJECTILE | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/rocket1i.wav", "", "progs/spike.mdl", '0 1000 0', '4 0 16', 2, 0, 0.1 },
			{ -8, ANIM_SOUND | ANIM_PROJECTILE | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/rocket1i.wav", "", "progs/spike.mdl", '0 1000 0', '-4 0 16', 1, 0, 0.1 }
		}
	},

	// 5: super nailgun
	{
		"progs/v_nail2.mdl", 0.2, 5, IT_SUPER_NAILGUN, AMMO_NAILS, 2, 3,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ -8, ANIM_SOUND | ANIM_PROJECTILE | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/spike2.wav", "", "progs/s_spike.mdl", '0 1000 0', '0 0 16', 2, 0, 0.1 },
			{ -8, ANIM_SOUND | ANIM_PROJECTILE | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/spike2.wav", "", "progs/s_spike.mdl", '0 1000 0', '0 0 16', 1, 0, 0.1 }
		}
	},

	// 6: grenade launcher. Grenades leave from the player origin with no offset.
	// Outside yawn mode the server adds a random 10 units a second of spread,
	// which cannot be predicted and is not: it is under a unit of travel by the
	// time the server's grenade takes over.
	{
		"progs/v_rock.mdl", 0.6, 6, IT_GRENADE_LAUNCHER, AMMO_ROCKETS, 1, 7,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ 1, ANIM_SOUND | ANIM_PROJECTILE,
			  "weapons/grenade.wav", "", "progs/grenade.mdl", '0 600 200', '0 0 0', 2, 0, 0.1 },
			{ 2, 0, "", "", "", '0 0 0', '0 0 0', 3, 0, 0.1 },
			{ 3, 0, "", "", "", '0 0 0', '0 0 0', 4, 0, 0.1 },
			{ 4, 0, "", "", "", '0 0 0', '0 0 0', 5, 0, 0.1 },
			{ 5, 0, "", "", "", '0 0 0', '0 0 0', 6, 0, 0.1 },
			{ 6, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 }
		}
	},

	// 7: rocket launcher. Rockets fly at 2000 while quad-boosted in midair
	// mode, see Weapon_ProjectileSpeedScale.
	{
		"progs/v_rock2.mdl", 0.8, 7, IT_ROCKET_LAUNCHER, AMMO_ROCKETS, 1, 7,
		{
			{ 0, ANIM_DEFAULT | ANIM_ATTACK, "", "", "", '0 0 0', '0 0 0', 1, 0, 0 },
			{ 1, ANIM_SOUND | ANIM_PROJECTILE,
			  "weapons/sgun1.wav", "", "progs/missile.mdl", '0 1000 0', '0 8 16', 2, 0, 0.1 },
			{ 2, 0, "", "", "", '0 0 0', '0 0 0', 3, 0, 0.1 },
			{ 3, 0, "", "", "", '0 0 0', '0 0 0', 4, 0, 0.1 },
			{ 4, 0, "", "", "", '0 0 0', '0 0 0', 5, 0, 0.1 },
			{ 5, 0, "", "", "", '0 0 0', '0 0 0', 6, 0, 0.1 },
			{ 6, 0, "", "", "", '0 0 0', '0 0 0', 0, 0, 0.1 }
		}
	},

	// 8: lightning gun. State 0 is the only attack entry without ANIM_DEFAULT,
	// so firing starts there; states 1 and 2 loop while +attack is held. Its
	// refire is fixed at LG_ATTACK_TIME rather than the table's attack_time,
	// matching the server's own special case.
	//
	// The server fires the first bolt in the frame the trigger is pulled, by
	// running its state 1 straight away. State 0 stands for both: it shows
	// frame 1 and hands over to state 2.
	{
		"progs/v_light.mdl", 0.1, 8, IT_LIGHTNING, AMMO_CELLS, 1, 3,
		{
			{ 1, ANIM_ATTACK | ANIM_SOUND | ANIM_SOUND2 | ANIM_SOUNDAUTO | ANIM_LGBEAM,
			  "weapons/lstart.wav", "weapons/lhit.wav", "", '0 0 0', '0 0 0', 2, 0, 0.1 },
			{ -4, ANIM_SOUND | ANIM_LGBEAM | ANIM_LTIME | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/lhit.wav", "", "", '0 0 0', '0 0 0', 2, 0, 0.1 },
			{ -4, ANIM_SOUND | ANIM_LGBEAM | ANIM_LTIME | ANIM_ATTACK | ANIM_BRANCH,
			  "weapons/lhit.wav", "", "", '0 0 0', '0 0 0', 1, 0, 0.1 }
		}
	},

	// 9: grappling hook. Only what selects it is here. It has no animation to
	// walk: what it does is in hook.qc, and its model depends on the server,
	// see Weapon_ModelIndex.
	{
		"", 0.1, 22, IT_HOOK, AMMO_NONE, 0, 1,
		{
			{ 0, ANIM_DEFAULT, "", "", "", '0 0 0', '0 0 0', 0, 0, 0 }
		}
	}
};

// Cached model indices, filled on first use: the view model is looked up on
// every rendered frame.
static float weapon_modelindex[weapons.length];

// Whether an index names a weapon: every row but the empty one does.
float Weapon_Valid(float idx)
{
	return idx > WEAPON_NONE && idx < WEAPON_COUNT;
}

float Weapon_ModelIndex(float idx)
{
	float mdl;

	if (!Weapon_Valid(idx))
		return 0;

	// A server with the custom CTF models shows a star, and others the axe.
	// Which is not known until the server says, so it is not cached.
	if (idx == WEAPON_HOOK)
		return getmodelindex(hook_custom_models ? "progs/v_star.mdl" : "progs/v_axe.mdl");

	mdl = weapon_modelindex[idx];

	if (!mdl)
	{
		mdl = getmodelindex(weapons[idx].model);
		weapon_modelindex[idx] = mdl;
	}

	return mdl;
}

/*
 * A weapon's bit in cl_predict_weaponsound, or 0 when it has none: 2 for the
 * axe and twice as much for each weapon after it, to 256 for the lightning
 * gun. They are the weapons the impulses 1 to 8 select, and the bit goes by
 * the impulse.
 */
float Weapon_SoundBit(float idx)
{
	float bit = 1;
	float impulse;

	if (!Weapon_Valid(idx))
		return 0;

	impulse = weapons[idx].impulse;

	if (impulse > 8)
		return 0;

	for (float i = 0; i < impulse; i++)
		bit *= 2;

	return bit;
}

/*
 * The weapon an impulse selects, or 0 when the impulse names none.
 *
 * It is looked up by field: an impulse need not be the index of the weapon it
 * selects.
 */
float Weapon_ForImpulse(float impulse)
{
	for (float i = WEAPON_AXE; i < WEAPON_COUNT; i++)
	{
		if (weapons[i].impulse == impulse)
			return i;
	}

	return WEAPON_NONE;
}

// Refire delay. Yawn mode slows the super shotgun; the lightning gun ignores
// the table entirely.
float Weapon_AttackTime(float idx, float predflags)
{
	if (idx == WEAPON_SUPER_SHOTGUN && (predflags & PRDFL_YAWNMODE))
		return 0.8;

	return weapons[idx].attack_time;
}

// Nails fly at 1800 in yawn mode, and a quad-boosted rocket in midair mode
// flies at 2000 instead of 1000.
float Weapon_ProjectileSpeedScale(float idx, float predflags)
{
	if ((idx == WEAPON_NAILGUN || idx == WEAPON_SUPER_NAILGUN)
		&& (predflags & PRDFL_YAWNMODE))
	{
		return 1.8;
	}

	if (idx == WEAPON_ROCKET_LAUNCHER && (predflags & PRDFL_MIDAIR))
		return 2;

	return 1;
}

// The effect bits the server puts on a projectile. In midair mode a quad-boosted
// rocket glows blue.
float Weapon_ProjectileEffects(float idx, float predflags)
{
	if (idx == WEAPON_ROCKET_LAUNCHER && (predflags & PRDFL_MIDAIR))
		return SVEF_BLUE;

	return 0;
}

// Yawn mode fires nails straight down the middle instead of alternating.
vector Weapon_ProjectileOffset(float idx, float predflags, vector off)
{
	if ((idx == WEAPON_NAILGUN || idx == WEAPON_SUPER_NAILGUN)
		&& (predflags & PRDFL_YAWNMODE))
	{
		off_x = 0;
	}

	return off;
}

/*
 * The view angles a weapon is fired along. The server never throws a grenade
 * steeper than 70 degrees up, so that on a server which lets the view pitch
 * further it still goes up and not behind the player.
 */
vector Weapon_AimAngles(float idx, vector angles)
{
	if (idx == WEAPON_GRENADE_LAUNCHER && angles_x < -70)
		angles_x = -70;

	return angles;
}

void Weapon_PrecacheAll(void)
{
	string name;

	for (float w = WEAPON_AXE; w < WEAPON_COUNT; w++)
	{
		float count = weapons[w].anim_count;

		name = weapons[w].model;
		if (name != "")
			precache_model(name);

		for (float a = 0; a < count; a++)
		{
			name = weapons[w].anim[a].sound;
			if (name != "")
				precache_sound(name);

			name = weapons[w].anim[a].sound2;
			if (name != "")
				precache_sound(name);

			name = weapons[w].anim[a].proj_model;
			if (name != "")
				precache_model(name);
		}
	}
}
