/*
 *  QWProgs-DM
 *  Copyright (C) 2004  [sd] angel
 *
 *  This code is based on QuakeWorld DM mod code by Id Software, Inc.
 *
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
 *
 *
 *  $Id$
 */

#include "g_local.h"

/*
 QuakeEd only writes a single float for angles (bad idea), so up and down are
 just constant angles.
 */
void SetMovedir(void)
{
	if (VectorCompareF(self->s.v.angles, 0, -1, 0))
	{
		SetVector(self->s.v.movedir, 0, 0, 1);
	}
	else if (VectorCompareF(self->s.v.angles, 0, -2, 0))
	{
		SetVector(self->s.v.movedir, 0, 0, -1);
	}
	else
	{
		trap_makevectors(self->s.v.angles);
		VectorCopy(g_globalvars.v_forward, self->s.v.movedir);
	}

	SetVector(self->s.v.angles, 0, 0, 0);
}

/*
 ================
 InitTrigger
 ================
 */
void InitTrigger(void)
{
// trigger angles are used for one-way touches.  An angle of 0 is assumed
// to mean no restrictions, so use a yaw of 360 instead.
	if (!VectorCompareF(self->s.v.angles, 0, 0, 0))
	{
		SetMovedir();
	}

	self->s.v.solid = SOLID_TRIGGER;
	setmodel(self, self->model);	// set size and link into world
	self->s.v.movetype = MOVETYPE_NONE;
	self->s.v.modelindex = 0;
	self->model = "";
}

void SUB_CalcMoveDone(void);

// Whether a mover is on its way somewhere SUB_CalcMove() has sent it.
static qbool MoverMoving(gedict_t *mover)
{
	return (mover->think == (func_t) SUB_CalcMoveDone) && !VectorCompareF(mover->s.v.velocity, 0, 0, 0);
}

/*
 * The server time of the frame the movers were last moved in, or are about to
 * be: their origin and ltime are as of it.
 */
float mover_frame_time;

/*
 * A plat, a door or a train handed to csprogs, which moves it on the client's
 * clock from what it is told here: where it is, where it is going, and the
 * server time it gets there. It is told again whenever that changes.
 */
static qbool SendEntity_Mover(int sendflags)
{
	/*
	 * The origin and ltime are as of the last physics frame, and a mover is
	 * often sent later than that: when the client's packet comes in between
	 * frames, or when the engine sends again what it takes for lost. Stamped
	 * with the time of sending, it would be put behind where it is, by a
	 * different amount each time.
	 */
	float now = mover_frame_time;
	float arrival = now;
	vec3_t dest;
	int i;

	// who is sent it, the demo recorder too: see SendEntity_Projectile()
	if ((other != world) && !iKey(other, "csqcactive"))
	{
		return false;
	}

	WriteByte(MSG_CSQC, ENT_MOVER);

	// A first send arrives with every bit set, also those that mean nothing here.
	sendflags &= MOVER_INITIAL;
	WriteByte(MSG_CSQC, sendflags);

	if (sendflags & MOVER_MODEL)
	{
		WriteShort(MSG_CSQC, self->s.v.modelindex);
	}

	if (sendflags & MOVER_MOVE)
	{
		VectorCopy(self->s.v.origin, dest);

		/*
		 * ltime is the mover's own clock, which stands still while something
		 * blocks it. What is left of the move on that clock is what is left of
		 * it from now on, as long as nothing does. One that is held up is sent
		 * as standing: a client that took it on from here would have it inside
		 * the player it is held up by, where their physics cannot move them.
		 */
		if (MoverMoving(self) && !self->mover_stalled)
		{
			VectorCopy(self->finaldest, dest);
			arrival = now + (self->s.v.nextthink - self->s.v.ltime);
		}

		/*
		 * As floats: a coord is rounded to an eighth of a unit unless the
		 * client was given float coords, and the client's mover would be that
		 * far from this one, with what stands on it.
		 */
		for (i = 0; i < 3; i++)
		{
			WriteFloat(MSG_CSQC, self->s.v.origin[i]);
		}

		for (i = 0; i < 3; i++)
		{
			WriteFloat(MSG_CSQC, dest[i]);
		}

		WriteFloat(MSG_CSQC, now);
		WriteFloat(MSG_CSQC, arrival);
	}

	return true;
}

// Whether a mover has been handed to csprogs; see HandOffMover().
qbool MoverHandedOff(gedict_t *mover)
{
	return mover->SendEntity == (func_t) SendEntity_Mover;
}

/*
 * A handed-off mover has set off, turned back or arrived, or been put
 * somewhere without a move, as a train is on its first corner: its clients are
 * told at once, and the watch on it in UpdateMoverSendNeeded() starts over.
 * Anything else that moves this way is left alone.
 */
void MoverChanged(gedict_t *mover)
{
	if (!MoverHandedOff(mover))
	{
		return;
	}

	SetSendNeeded(mover, MOVER_MOVE, 0);
	mover->mover_ltime = 0;
	mover->mover_stalled = false;
}

/*
 * On a map that runs with KTX's own antilag a plat, a door or a train is
 * handed to csprogs, as rockets are. A client running csqc is no longer sent
 * it as an entity, and moves it itself; any other client still is. Without
 * that antilag such a client is sent nothing to move its player by, and its
 * engine's prediction has to have the mover to stand them on.
 */
void HandOffMover(gedict_t *mover)
{
	if (!IsAntilag1() || !ExtFieldCanSetSendEntity() || !HAVEEXTENSION(G_SETSENDNEEDED))
	{
		return;
	}

	ExtFieldSetSendEntity(mover, (func_t) SendEntity_Mover);
	// wherever they are: a client is through a teleporter a round trip before the
	// server sends what is at the other end, and a floor there would be missing
	ExtFieldSetPvsFlags(mover, 3);
}

/*
 * Something in the way holds a mover where it is while the server's clock runs
 * on, and a client moving it by that clock would carry it on through. The
 * engine leaves a pusher's ltime alone while it cannot push, and gives it less
 * than the frame when sv_maxtic cuts a long frame short, so an ltime that does
 * not keep up with the server time says the client must be told again. Once it
 * keeps up again it is told once more, or the client would leave it standing
 * where it was last told it stood.
 */
void UpdateMoverSendNeeded(void)
{
	float frame = g_globalvars.time - mover_frame_time;
	gedict_t *mover;
	qbool moving;

	mover_frame_time = g_globalvars.time;

	for (mover = world; (mover = nextent(mover));)
	{
		if (!MoverHandedOff(mover))
		{
			continue;
		}

		moving = MoverMoving(mover);

		if (moving && mover->mover_ltime && (mover->s.v.ltime < mover->mover_ltime))
		{
			SetSendNeeded(mover, MOVER_MOVE, 0);
			mover->mover_stalled = true;
		}
		else if (mover->mover_stalled)
		{
			SetSendNeeded(mover, MOVER_MOVE, 0);
			mover->mover_stalled = false;
		}

		/*
		 * The frame about to run covers this much server time, and a mover
		 * nothing holds up gets all of it. Half of it is enough to tell the two
		 * apart, and leaves room for the rounding of float times.
		 */
		mover->mover_ltime = moving ? mover->s.v.ltime + frame / 2 : 0;
	}
}

/*
 =============
 SUB_CalcMove

 calculate self.velocity and self.nextthink to reach dest from
 self.origin traveling at speed
 ===============
 */
void SUB_CalcMoveEnt(gedict_t *ent, vec3_t tdest, float tspeed, void (*func)(void))
{
	gedict_t *stemp;

	stemp = self;
	self = ent;

	SUB_CalcMove(tdest, tspeed, func);
	self = stemp;
}

void SUB_CalcMove(vec3_t tdest, float tspeed, void (*func)(void))
{
	vec3_t vdestdelta;
	float len, traveltime;

	if (!tspeed)
	{
		G_Error("No speed is defined!");
	}

	self->think1 = func;
	VectorCopy(tdest, self->finaldest);
	self->think = (func_t) SUB_CalcMoveDone;

	if (VectorCompare(tdest, self->s.v.origin))
	{
		SetVector(self->s.v.velocity, 0, 0, 0);
		self->s.v.nextthink = self->s.v.ltime + 0.1;
		MoverChanged(self);

		return;
	}

// set destdelta to the vector needed to move
	VectorSubtract(tdest, self->s.v.origin, vdestdelta)
// calculate length of vector
	len = vlen(vdestdelta);

// divide by speed to get time to reach dest
	traveltime = len / tspeed;

	if (traveltime < 0.03)
	{
		traveltime = 0.03;
	}

// set nextthink to trigger a think when dest is reached
	self->s.v.nextthink = self->s.v.ltime + traveltime;

// scale the destdelta vector by the time spent traveling to get velocity
	VectorScale(vdestdelta, (1 / traveltime), self->s.v.velocity);
	//self.velocity = vdestdelta * (1/traveltime); // qcc won't take vec/float 
	MoverChanged(self);
}

/*
 ============
 After moving, set origin to exact final destination
 ============
 */
void SUB_CalcMoveDone(void)
{
	/*
	 * Only a mover that was on its way has anything new for its clients. One
	 * held where it is comes through here again and again; see train_wait().
	 */
	qbool arrived = MoverMoving(self);

	setorigin(self, PASSVEC3(self->finaldest));

	SetVector(self->s.v.velocity, 0, 0, 0);
	if (arrived)
	{
		MoverChanged(self);
	}
	//self->s.v.nextthink = -1;
	if (self->think1)
	{
		self->think1();
	}
}

/*
 =============
 SUB_CalcAngleMove

 calculate self.avelocity and self.nextthink to reach destangle from
 self.angles rotating

 The calling function should make sure self.think is valid
 ===============
 */
/*void(entity ent, vector destangle, float tspeed, void() func) SUB_CalcAngleMoveEnt =
 {
 local entity  stemp;
 stemp = self;
 self = ent;
 SUB_CalcAngleMove (destangle, tspeed, func);
 self = stemp;
 }

 void SUB_CalcAngleMove(vector destangle, float tspeed, void() func)
 {
 local vector destdelta;
 local float  len, traveltime;

 if (!tspeed)
 objerror("No speed is defined!");

 // set destdelta to the vector needed to move
 destdelta = destangle - self.angles;
 
 // calculate length of vector
 len = vlen (destdelta);
 
 // divide by speed to get time to reach dest
 traveltime = len / tspeed;

 // set nextthink to trigger a think when dest is reached
 self.nextthink = self.ltime + traveltime;

 // scale the destdelta vector by the time spent traveling to get velocity
 self.avelocity = destdelta * (1 / traveltime);
 
 self.think1 = func;
 self.finalangle = destangle;
 self.think = SUB_CalcAngleMoveDone;
 }*/

/*
 ============
 After rotating, set angle to exact final angle
 ============
 */
/*void SUB_CalcAngleMoveDone(gedict_t*self)
 {

 VectorCopy(self->finalangle,self->s.v.angles ); 
 SetVector(self->s.v.avelocity,0,0,0);
 self->s.v.nextthink = -1;
 if (self->think1)
 self->think1();
 }*/

//=============================================================================
void SUB_UseTargets(void);
gedict_t *activator;

void DelayThink(void)
{
	activator = PROG_TO_EDICT(self->s.v.enemy);

	SUB_UseTargets();
	ent_remove(self);
}

/*
 ==============================
 SUB_UseTargets

 the global "activator" should be set to the entity that initiated the firing.

 If self.delay is set, a DelayedUse entity will be created that will actually
 do the SUB_UseTargets after that many seconds have passed.

 Centerprints any self.message to the activator.

 Removes all entities with a targetname that match self.killtarget,
 and removes them, so some events can remove other triggers.

 Search for (string)targetname in all entities that
 match (string)self.target and call their .use function

 ==============================
 */
void SUB_UseTargets(void)
{
	gedict_t *t, *stemp, *otemp, *act;

//
// check for a delay
//
	if (self->delay)
	{
		// create a temp object to fire at a later time
		t = spawn();
		t->classname = "DelayedUse";
		t->s.v.nextthink = g_globalvars.time + self->delay;
		t->think = (func_t) DelayThink;
		t->s.v.enemy = EDICT_TO_PROG(activator);
		t->message = self->message;
		t->killtarget = self->killtarget;
		t->target = self->target;

		return;
	}

//
// print the message
//activator->classname && 
	if ((activator->ct == ctPlayer) && self->message)
	{
		if (strneq(self->message, ""))
		{
			G_centerprint(activator, "%s", self->message);
			if (!self->noise)
			{
				sound(activator, CHAN_VOICE, "misc/talk.wav", 1, ATTN_NORM);
			}
		}
	}
//
// kill the killtagets
//
	if (self->killtarget)
	{
		t = world;
		do
		{
			t = find(t, FOFS(targetname), self->killtarget);
			if (!t)
			{
				return;
			}

			ent_remove(t);
		} while (1);
	}
//
// fire targets
//
	if (self->target)
	{
		act = activator;
		t = world;
		do
		{
			t = find(t, FOFS(targetname), self->target);
			if (!t)
			{
				return;
			}

			stemp = self;
			otemp = other;
			self = t;
			other = stemp;
			//if (self.use != SUB_Null)
			{
				if (self->use)
				{
					((void (*)(void))(self->use))();
				}
			}

			self = stemp;
			other = otemp;
			activator = act;
		} while (1);
	}

}
