/*
 * Entry points: what the engine calls, and the order things happen in a frame.
 */

// ==========================================================================
// Entry points
// ==========================================================================

void CSQC_Init(float apilevel, string enginename, float engineversion)
{
	engine_is_ezquake = (enginename == "ezQuake");

	// All motion here is integrated per frame; the engine's own entity physics
	// runs on a coarse tick that would visibly stutter a close-up rocket.
	physics_mode = 0;

	Weapon_PrecacheAll();
	Sound_Reset();
	MoveSound_Init();
	Move_Init();
	Mover_Init();
	Teleport_Init();
	Hook_Init();
	WeaponState_Reset();
	Beam_Clear();

	viewweapon = spawn();
	viewweapon.renderflags = RF_VIEWMODEL;
	// It doubles as the entity the predicted bolt traces with; see Beam_Draw.
	viewweapon.dimension_hit = TRACE_SKIP_NETWORK;

	sv_gravity = DEFAULT_GRAVITY;
}

void CSQC_Shutdown(void)
{
	// The progs is torn down wholesale on map change; nothing to release.
}

void CSQC_Ent_Update(float isnew)
{
	float kind = readbyte();

	replay_news = TRUE;

	switch (kind)
	{
	case ENT_WEAPONINFO:
		WeaponState_Parse(isnew);
		break;

	case ENT_PROJECTILE:
		Projectile_Parse(isnew);
		break;

	case ENT_HOOKINFO:
		Hook_Parse(isnew);
		break;

	case ENT_MOVEINFO:
		Move_Parse(isnew);
		break;

	case ENT_MOVER:
		Mover_Parse(isnew);
		break;

	case ENT_TELEPORT:
		Teleport_Parse(isnew);
		break;

	case ENT_PUSH:
		Push_Parse();
		break;

	default:
		// Anything else means our idea of the stream has diverged from the
		// server's, and every following byte is garbage.
		error(sprintf("csqc: unknown entity type %g\n", kind));
	}
}

void CSQC_Ent_Remove(void)
{
	replay_news = TRUE;

	if (autocvar_cl_predict_debug)
		print(sprintf("csqc: server removed #%g\n", self.entnum));

	if (self.entnum == hook_own_entnum)
		hook_own_entnum = 0;

	// no longer one to stand on, for whatever still names it; see Mover_Ridden
	self.is_mover = FALSE;

	remove(self);
}

/*
 * Temp entities come past here before the engine draws them. Returning false
 * rewinds the read, so the engine parses and draws one exactly as it normally
 * would, which is what becomes of all but an explosion or a teleporter's flash
 * the player has been shown already. Returning true takes it from the engine,
 * and then all of it has to have been read.
 */
float CSQC_Parse_TempEntity(void)
{
	float kind = readbyte();
	vector org;

	if (kind == TE_EXPLOSION)
	{
		org = Read_Coords();

		return Knock_ServerExplosion(org);
	}

	if (kind == TE_TELEPORT)
	{
		org = Read_Coords();

		return Teleport_ServerFog(org);
	}

	if (kind == TE_LIGHTNING2)
	{
		// The server's beam for us has caught up with the predicted one.
		if (readshort() == player_localentnum)
			return Beam_ServerArrived();

		return FALSE;
	}

	return FALSE;
}

void CSQC_UpdateView(float vwidth, float vheight, float notmenu)
{
	clearscene();

	Pred_UpdateGravity();
	Pred_RecordOrigin();

	// Coming back into play: every prediction we hold belongs to the life that
	// just ended.
	if (Pred_UpdatePlayer())
	{
		WeaponState_Discard();
		Move_Discard();
	}

	// The plats, doors and trains the server hands us move on our clock;
	// see mover.qc.
	Mover_Frame();

	Move_FrameBegin();
	Hook_FrameBegin();

	/*
	 * Replay first. addentities() runs the projectile predraws and turns beams
	 * into render entities as it goes, so anything spawned or drawn after it
	 * would not appear until the next frame.
	 */
	WeaponState_Replay();

	/*
	 * The player is drawn where the replay has them, which is not where the
	 * engine's prediction does while a hook pulls them or their own splash
	 * kicks them. The view goes with them. Before anything is drawn: the beam
	 * starts at the player, and projectiles ask how far from the view they are.
	 */
	Move_ApplyView();
	Teleport_ApplyView();

	// After the view is made, as V_CalcRefdef turns both off as clearscene does.
	setproperty(VF_DRAWENGINESBAR, TRUE);
	setproperty(VF_DRAWCROSSHAIR, TRUE);

	Beam_Draw();
	Hook_Draw();

	addentities(MASK_ENGINE);

	// Fall back to the engine's view model whenever we decline to draw one, so
	// the player is never left without a gun.
	if (!WeaponState_Present())
		addentities(MASK_VIEWMODEL);

	renderscene();
}

// The server sets the player's view. Returning false leaves that to the engine.
float CSQC_Parse_SetAngles(vector angles, float isdelta)
{
	if (!isdelta)
	{
		Teleport_ForgetTurn();
		Pred_Turned(angles);
	}

	return FALSE;
}

/*
 * The engine asks before playing any server sound. Returning true drops it,
 * which is how the server's echo of a sound we already predicted is suppressed.
 */
float CSQC_Event_Sound(float entnum, float channel, string soundname,
                       float vol, float attenuation, vector pos,
                       float pitchmod, float flags)
{
	// A teleport is shown with its sound whatever the weapon's are left to.
	if (Teleport_ServerSound(entnum, soundname, pos))
		return TRUE;

	// So is the player's own jump or landing.
	if (MoveSound_Server(entnum, channel, soundname, vol))
		return TRUE;

	if (!Pred_WeaponEnabled() || !autocvar_cl_predict_weaponsound)
		return FALSE;

	// Nothing was predicted for this state, so the server's sound is the only one.
	if (!Pred_ServerAllows(ws_server.predflags))
		return FALSE;

	// Only ever silence our own weapon. While spectating, player_localentnum is
	// the tracked player, whose sounds we are not predicting.
	if (!player_playable)
		return FALSE;

	// Our hook makes its own sound where it lands.
	if (entnum != player_localentnum && (!hook_own_entnum || entnum != hook_own_entnum))
		return FALSE;

	return Sound_Consume(soundname, channel);
}

// Declared __used by the engine definitions, so it must exist.
void CSQC_Input_Frame(void)
{
}
