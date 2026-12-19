use std::collections::BTreeMap;

use rand_chacha::ChaCha8Rng;
use smallvec::SmallVec;

use crate::executor::Executor;
use crate::network::{Message, Network};
use crate::types::{
    merge_deps, normalize_deps, Ballot, Command, Deps, InstanceId, ReplicaId, Slot, Status,
};

#[derive(Clone, Debug)]
pub struct PreAcceptReply {
    pub from: ReplicaId,
    pub seq: u32,
    pub deps: Deps,
}

#[derive(Clone, Debug)]
pub struct PrepareReply {
    pub from: ReplicaId,
    pub status: Status,
    pub cmd: Command,
    pub seq: u32,
    pub deps: Deps,
    pub accepted_ballot: Ballot,
    pub from_initial_leader: bool,
}

#[derive(Clone, Debug)]
pub struct InstanceRecord {
    pub cmd: Command,
    pub seq: u32,
    pub deps: Deps,
    pub ballot: Ballot,
    pub accepted_ballot: Ballot,
    pub status: Status,
    // Leader / coordinator protocol tracking
    pub init_seq: u32,
    pub init_deps: Deps,
    pub preaccept_replies: SmallVec<[PreAcceptReply; 8]>,
    pub accept_oks: SmallVec<[ReplicaId; 8]>,
    pub prepare_replies: SmallVec<[PrepareReply; 8]>,
    pub try_preaccept_oks: u8,
    pub try_preaccept_nacks: u8,
    pub fast_path_done: bool,
    pub accept_started: bool,
    pub recovery_active: bool,
}

impl InstanceRecord {
    pub fn empty(ballot: Ballot) -> Self {
        Self {
            cmd: Command::Noop,
            seq: 0,
            deps: SmallVec::new(),
            ballot,
            accepted_ballot: Ballot::initial(0),
            status: Status::Empty,
            init_seq: 0,
            init_deps: SmallVec::new(),
            preaccept_replies: SmallVec::new(),
            accept_oks: SmallVec::new(),
            prepare_replies: SmallVec::new(),
            try_preaccept_oks: 0,
            try_preaccept_nacks: 0,
            fast_path_done: false,
            accept_started: false,
            recovery_active: false,
        }
    }
}

#[derive(Default, Clone, Debug)]
pub struct ReplicaMetrics {
    pub fast_commits: u64,
    pub slow_commits: u64,
    pub recoveries_started: u64,
    pub recoveries_committed: u64,
    pub try_preaccepts: u64,
    pub dependency_edges: u64,
}

pub struct Replica {
    pub id: ReplicaId,
    pub num_replicas: usize,
    pub slow_quorum: usize,
    pub fast_quorum: usize,
    pub next_slot: Slot,
    pub instances: BTreeMap<InstanceId, InstanceRecord>,
    key_index: Vec<Vec<InstanceId>>,
    pub executor: Executor,
    pub metrics: ReplicaMetrics,
    recovery_scheduled: BTreeMap<InstanceId, u64>,
}

impl Replica {
    pub fn new(id: ReplicaId, num_replicas: usize, num_keys: usize) -> Self {
        let f = (num_replicas - 1) / 2;
        let slow_quorum = f + 1;
        // Safe EPaxos fast quorum: F = f + floor((f + 1) / 2) + 1 (capped at N)
        let fast_quorum = (f + (f + 1) / 2 + 1).min(num_replicas);
        Self {
            id,
            num_replicas,
            slow_quorum,
            fast_quorum,
            next_slot: 0,
            instances: BTreeMap::new(),
            key_index: vec![Vec::new(); num_keys],
            executor: Executor::new(num_keys),
            metrics: ReplicaMetrics::default(),
            recovery_scheduled: BTreeMap::new(),
        }
    }

    fn index_instance(&mut self, inst: InstanceId, cmd: Command) {
        if matches!(cmd, Command::Noop) {
            return;
        }
        let nkeys = self.key_index.len();
        for k in cmd.key_footprint() {
            let bucket = &mut self.key_index[(k as usize) % nkeys];
            if !bucket.contains(&inst) {
                bucket.push(inst);
            }
        }
    }

    /// Compute interfering dependencies & next sequence number from local instance space.
    fn compute_interference(&self, self_id: InstanceId, cmd: Command) -> (u32, Deps) {
        if matches!(cmd, Command::Noop) {
            return (1, SmallVec::new());
        }
        let mut deps: Deps = SmallVec::new();
        let mut max_seq: u32 = 0;
        let nkeys = self.key_index.len();

        for k in cmd.key_footprint() {
            for &other_id in &self.key_index[(k as usize) % nkeys] {
                if other_id == self_id {
                    continue;
                }
                if let Some(orec) = self.instances.get(&other_id) {
                    if orec.status != Status::Empty && cmd.interferes_with(&orec.cmd) {
                        if orec.seq > max_seq {
                            max_seq = orec.seq;
                        }
                        if !deps.contains(&other_id) {
                            deps.push(other_id);
                        }
                    }
                }
            }
        }
        normalize_deps(&mut deps, self_id);
        (max_seq + 1, deps)
    }

    pub fn handle_message(&mut self, msg: Message, net: &mut Network, rng: &mut ChaCha8Rng) {
        if net.crashed[self.id as usize] {
            return;
        }
        match msg {
            Message::ClientSubmit { cmd } => self.on_client_submit(cmd, net, rng),
            Message::PreAccept {
                from,
                inst,
                cmd,
                seq,
                deps,
                ballot,
            } => self.on_preaccept(from, inst, cmd, seq, deps, ballot, net, rng),
            Message::PreAcceptOk {
                from,
                inst,
                seq,
                deps,
                ballot,
            } => self.on_preaccept_ok(from, inst, seq, deps, ballot, net, rng),
            Message::Accept {
                from,
                inst,
                cmd,
                seq,
                deps,
                ballot,
            } => self.on_accept(from, inst, cmd, seq, deps, ballot, net, rng),
            Message::AcceptOk { from, inst, ballot } => {
                self.on_accept_ok(from, inst, ballot, net, rng)
            }
            Message::Commit {
                inst,
                cmd,
                seq,
                deps,
            } => self.on_commit(inst, cmd, seq, deps, net),
            Message::Prepare { from, inst, ballot } => {
                self.on_prepare(from, inst, ballot, net, rng)
            }
            Message::PrepareOk {
                from,
                inst,
                ballot,
                status,
                cmd,
                seq,
                deps,
                accepted_ballot,
                from_initial_leader,
            } => self.on_prepare_ok(
                from,
                inst,
                ballot,
                status,
                cmd,
                seq,
                deps,
                accepted_ballot,
                from_initial_leader,
                net,
                rng,
            ),
            Message::TryPreAccept {
                from,
                inst,
                cmd,
                seq,
                deps,
                ballot,
            } => self.on_try_preaccept(from, inst, cmd, seq, deps, ballot, net, rng),
            Message::TryPreAcceptOk {
                inst,
                ballot,
                ok,
            } => self.on_try_preaccept_ok(inst, ballot, ok, net, rng),
            Message::RecoveryCheck { inst } => self.start_recovery(inst, net, rng),
        }
    }

    fn on_client_submit(&mut self, cmd: Command, net: &mut Network, rng: &mut ChaCha8Rng) {
        let inst = InstanceId {
            replica: self.id,
            slot: self.next_slot,
        };
        self.next_slot += 1;

        let (seq, deps) = self.compute_interference(inst, cmd);
        let ballot = Ballot::initial(self.id);

        let mut rec = InstanceRecord::empty(ballot);
        rec.cmd = cmd;
        rec.seq = seq;
        rec.deps = deps.clone();
        rec.init_seq = seq;
        rec.init_deps = deps.clone();
        rec.accepted_ballot = ballot;
        rec.status = Status::PreAccepted;

        self.metrics.dependency_edges += deps.len() as u64;
        self.instances.insert(inst, rec);
        self.index_instance(inst, cmd);

        // Send PreAccept to nearest fast_quorum - 1 peers (plus all others if needed for resilience)
        let peers = net.nearest_peers(self.id);
        let send_count = peers.len(); // send to all peers; leader decides once fast_quorum-1 arrive
        for &p in peers.iter().take(send_count) {
            net.send(
                self.id,
                p,
                Message::PreAccept {
                    from: self.id,
                    inst,
                    cmd,
                    seq,
                    deps: deps.clone(),
                    ballot,
                },
                rng,
            );
        }
    }

    fn on_preaccept(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        mut seq: u32,
        mut deps: Deps,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        if let Some(existing) = self.instances.get(&inst) {
            if existing.ballot > ballot || existing.status >= Status::Committed {
                return;
            }
        }

        let (local_seq, local_deps) = self.compute_interference(inst, cmd);
        if local_seq > seq {
            seq = local_seq;
        }
        merge_deps(&mut deps, &local_deps, inst);

        let rec = self
            .instances
            .entry(inst)
            .or_insert_with(|| InstanceRecord::empty(ballot));
        rec.cmd = cmd;
        rec.seq = seq;
        rec.deps = deps.clone();
        rec.ballot = ballot;
        rec.accepted_ballot = ballot;
        rec.status = Status::PreAccepted;

        self.index_instance(inst, cmd);

        net.send(
            self.id,
            from,
            Message::PreAcceptOk {
                from: self.id,
                inst,
                seq,
                deps,
                ballot,
            },
            rng,
        );
    }

    fn on_preaccept_ok(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        let fast_needed = self.fast_quorum - 1;
        let action: Option<(bool, Command, u32, Deps, Ballot)> = {
            let Some(rec) = self.instances.get_mut(&inst) else {
                return;
            };
            if rec.ballot != ballot || rec.status != Status::PreAccepted || rec.accept_started {
                return;
            }
            if rec.preaccept_replies.iter().any(|r| r.from == from) {
                return;
            }
            rec.preaccept_replies.push(PreAcceptReply { from, seq, deps });

            if rec.preaccept_replies.len() < fast_needed {
                None
            } else {
                // Check if all replies agree on identical (seq, deps) matching leader's initial attrs
                let all_match = rec
                    .preaccept_replies
                    .iter()
                    .all(|r| r.seq == rec.init_seq && r.deps == rec.init_deps);

                if all_match {
                    rec.fast_path_done = true;
                    rec.accept_started = true;
                    rec.status = Status::Committed;
                    Some((true, rec.cmd, rec.seq, rec.deps.clone(), ballot))
                } else {
                    // Slow path: union all deps, max all seqs, start Paxos-Accept (Phase 2)
                    let mut merged_seq = rec.seq;
                    let mut merged_deps = rec.deps.clone();
                    for r in &rec.preaccept_replies {
                        if r.seq > merged_seq {
                            merged_seq = r.seq;
                        }
                        merge_deps(&mut merged_deps, &r.deps, inst);
                    }
                    rec.seq = merged_seq;
                    rec.deps = merged_deps.clone();
                    rec.status = Status::Accepted;
                    rec.accept_started = true;
                    rec.accept_oks.clear();
                    Some((false, rec.cmd, merged_seq, merged_deps, ballot))
                }
            }
        };

        if let Some((is_fast, cmd, final_seq, final_deps, b)) = action {
            if is_fast {
                self.metrics.fast_commits += 1;
                self.broadcast_commit(inst, cmd, final_seq, final_deps, net, rng);
                self.try_execute(net);
            } else {
                // Phase 2: send Accept to peers
                for p in 0..self.num_replicas as ReplicaId {
                    if p != self.id {
                        net.send(
                            self.id,
                            p,
                            Message::Accept {
                                from: self.id,
                                inst,
                                cmd,
                                seq: final_seq,
                                deps: final_deps.clone(),
                                ballot: b,
                            },
                            rng,
                        );
                    }
                }
            }
        }
    }

    fn on_accept(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        if let Some(existing) = self.instances.get(&inst) {
            if existing.ballot > ballot || existing.status >= Status::Committed {
                return;
            }
        }
        let rec = self
            .instances
            .entry(inst)
            .or_insert_with(|| InstanceRecord::empty(ballot));
        rec.cmd = cmd;
        rec.seq = seq;
        rec.deps = deps;
        rec.ballot = ballot;
        rec.accepted_ballot = ballot;
        rec.status = Status::Accepted;

        self.index_instance(inst, cmd);

        net.send(
            self.id,
            from,
            Message::AcceptOk {
                from: self.id,
                inst,
                ballot,
            },
            rng,
        );
    }

    fn on_accept_ok(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        let slow_needed = self.slow_quorum - 1;
        let commit_info: Option<(Command, u32, Deps, bool)> = {
            let Some(rec) = self.instances.get_mut(&inst) else {
                return;
            };
            if rec.ballot != ballot || rec.status != Status::Accepted {
                return;
            }
            if rec.accept_oks.contains(&from) {
                return;
            }
            rec.accept_oks.push(from);
            if rec.accept_oks.len() >= slow_needed {
                rec.status = Status::Committed;
                let was_rec = rec.recovery_active;
                rec.recovery_active = false;
                Some((rec.cmd, rec.seq, rec.deps.clone(), was_rec))
            } else {
                None
            }
        };

        if let Some((cmd, seq, deps, was_recovery)) = commit_info {
            if was_recovery {
                self.metrics.recoveries_committed += 1;
            } else {
                self.metrics.slow_commits += 1;
            }
            self.broadcast_commit(inst, cmd, seq, deps, net, rng);
            self.try_execute(net);
        }
    }

    fn broadcast_commit(
        &self,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        for p in 0..self.num_replicas as ReplicaId {
            if p != self.id {
                net.send(
                    self.id,
                    p,
                    Message::Commit {
                        inst,
                        cmd,
                        seq,
                        deps: deps.clone(),
                    },
                    rng,
                );
            }
        }
    }

    fn on_commit(
        &mut self,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        net: &mut Network,
    ) {
        let already_done = self
            .instances
            .get(&inst)
            .map(|r| r.status >= Status::Committed)
            .unwrap_or(false);
        if already_done {
            return;
        }
        let rec = self
            .instances
            .entry(inst)
            .or_insert_with(|| InstanceRecord::empty(Ballot::initial(inst.replica)));
        rec.cmd = cmd;
        rec.seq = seq;
        rec.deps = deps;
        rec.status = Status::Committed;
        rec.recovery_active = false;

        self.index_instance(inst, cmd);
        self.try_execute(net);
    }

    pub fn try_execute(&mut self, net: &mut Network) {
        let blockers = self.executor.execute_ready(&mut self.instances);
        for b in blockers {
            // Schedule an Explicit Prepare recovery check if this blocker isn't already scheduled recently
            let last = self.recovery_scheduled.get(&b).copied().unwrap_or(0);
            if net.now >= last + 180 {
                self.recovery_scheduled.insert(b, net.now);
                let delay = 220 + (self.id as u64) * 35;
                net.schedule_at(net.now + delay, self.id, Message::RecoveryCheck { inst: b });
            }
        }
    }

    pub fn start_recovery(&mut self, inst: InstanceId, net: &mut Network, rng: &mut ChaCha8Rng) {
        if let Some(rec) = self.instances.get(&inst) {
            if rec.status >= Status::Committed {
                self.try_execute(net);
                return;
            }
        }

        let next_ballot = match self.instances.get(&inst) {
            Some(r) => r.ballot.next_for(self.id),
            None => Ballot {
                epoch: 0,
                round: 1,
                replica: self.id,
            },
        };

        let self_reply = match self.instances.get(&inst) {
            Some(r) => PrepareReply {
                from: self.id,
                status: r.status,
                cmd: r.cmd,
                seq: r.seq,
                deps: r.deps.clone(),
                accepted_ballot: r.accepted_ballot,
                from_initial_leader: self.id == inst.replica,
            },
            None => PrepareReply {
                from: self.id,
                status: Status::Empty,
                cmd: Command::Noop,
                seq: 0,
                deps: SmallVec::new(),
                accepted_ballot: Ballot::initial(0),
                from_initial_leader: self.id == inst.replica,
            },
        };

        let rec = self
            .instances
            .entry(inst)
            .or_insert_with(|| InstanceRecord::empty(next_ballot));
        rec.ballot = next_ballot;
        rec.recovery_active = true;
        rec.prepare_replies.clear();
        rec.prepare_replies.push(self_reply);
        self.metrics.recoveries_started += 1;

        for p in 0..self.num_replicas as ReplicaId {
            if p != self.id {
                net.send(
                    self.id,
                    p,
                    Message::Prepare {
                        from: self.id,
                        inst,
                        ballot: next_ballot,
                    },
                    rng,
                );
            }
        }
    }

    fn on_prepare(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        let reply = if let Some(rec) = self.instances.get_mut(&inst) {
            if rec.ballot > ballot && rec.status < Status::Committed {
                return;
            }
            if rec.status < Status::Committed {
                rec.ballot = ballot;
            }
            Message::PrepareOk {
                from: self.id,
                inst,
                ballot,
                status: rec.status,
                cmd: rec.cmd,
                seq: rec.seq,
                deps: rec.deps.clone(),
                accepted_ballot: rec.accepted_ballot,
                from_initial_leader: self.id == inst.replica,
            }
        } else {
            self.instances.insert(inst, InstanceRecord::empty(ballot));
            Message::PrepareOk {
                from: self.id,
                inst,
                ballot,
                status: Status::Empty,
                cmd: Command::Noop,
                seq: 0,
                deps: SmallVec::new(),
                accepted_ballot: Ballot::initial(0),
                from_initial_leader: self.id == inst.replica,
            }
        };
        net.send(self.id, from, reply, rng);
    }

    #[allow(clippy::too_many_arguments)]
    fn on_prepare_ok(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
        status: Status,
        cmd: Command,
        seq: u32,
        deps: Deps,
        accepted_ballot: Ballot,
        from_initial_leader: bool,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        enum RecDecision {
            Commit(Command, u32, Deps),
            RunAccept(Command, u32, Deps),
            RunTryPreAccept(Command, u32, Deps),
        }

        let decision: Option<RecDecision> = {
            let Some(rec) = self.instances.get_mut(&inst) else {
                return;
            };
            if !rec.recovery_active || rec.ballot != ballot || rec.status >= Status::Committed {
                return;
            }
            if rec.prepare_replies.iter().any(|r| r.from == from) {
                return;
            }
            rec.prepare_replies.push(PrepareReply {
                from,
                status,
                cmd,
                seq,
                deps,
                accepted_ballot,
                from_initial_leader,
            });

            if rec.prepare_replies.len() < self.slow_quorum {
                None
            } else {
                // Rule 1: Any Committed/Executed reply -> immediately Commit
                if let Some(c) = rec
                    .prepare_replies
                    .iter()
                    .find(|r| r.status >= Status::Committed)
                {
                    let (cc, cs, cd) = (c.cmd, c.seq, c.deps.clone());
                    rec.cmd = cc;
                    rec.seq = cs;
                    rec.deps = cd.clone();
                    rec.status = Status::Committed;
                    rec.recovery_active = false;
                    Some(RecDecision::Commit(cc, cs, cd))
                }
                // Rule 2: Highest ballot Accepted reply -> Phase 2 Accept
                else if let Some(a) = rec
                    .prepare_replies
                    .iter()
                    .filter(|r| r.status == Status::Accepted)
                    .max_by_key(|r| r.accepted_ballot)
                {
                    let (ac, asq, ad) = (a.cmd, a.seq, a.deps.clone());
                    rec.cmd = ac;
                    rec.seq = asq;
                    rec.deps = ad.clone();
                    rec.status = Status::Accepted;
                    rec.accept_oks.clear();
                    Some(RecDecision::RunAccept(ac, asq, ad))
                } else {
                    // Rule 3: PreAccepted replies
                    let pre_list: Vec<PrepareReply> = rec
                        .prepare_replies
                        .iter()
                        .filter(|r| r.status == Status::PreAccepted)
                        .cloned()
                        .collect();
                    if pre_list.is_empty() {
                        // Safe Noop
                        rec.cmd = Command::Noop;
                        rec.seq = 0;
                        rec.deps.clear();
                        rec.status = Status::Accepted;
                        rec.accept_oks.clear();
                        Some(RecDecision::RunAccept(Command::Noop, 0, SmallVec::new()))
                    } else {
                        let max_b = pre_list.iter().map(|r| r.accepted_ballot).max().unwrap();
                        let top: Vec<&PrepareReply> = pre_list
                            .iter()
                            .filter(|r| r.accepted_ballot == max_b)
                            .collect();
                        // Count identical (seq, deps) groups
                        let mut best_group: Option<(&PrepareReply, usize)> = None;
                        for cand in &top {
                            let cnt = top
                                .iter()
                                .filter(|o| o.seq == cand.seq && o.deps == cand.deps)
                                .count();
                            if best_group.map(|(_, bc)| cnt > bc).unwrap_or(true) {
                                best_group = Some((cand, cnt));
                            }
                        }
                        let (best, count) = best_group.unwrap();
                        let threshold = (self.fast_quorum / 2).max(1);
                        if count >= threshold && !best.from_initial_leader {
                            let (bc, bs, bd) = (best.cmd, best.seq, best.deps.clone());
                            rec.cmd = bc;
                            rec.seq = bs;
                            rec.deps = bd.clone();
                            rec.status = Status::Accepted;
                            rec.accept_oks.clear();
                            Some(RecDecision::RunAccept(bc, bs, bd))
                        } else {
                            // TryPreAccept phase
                            let (bc, bs, bd) = (best.cmd, best.seq, best.deps.clone());
                            rec.cmd = bc;
                            rec.seq = bs;
                            rec.deps = bd.clone();
                            rec.try_preaccept_oks = 1;
                            rec.try_preaccept_nacks = 0;
                            Some(RecDecision::RunTryPreAccept(bc, bs, bd))
                        }
                    }
                }
            }
        };

        match decision {
            Some(RecDecision::Commit(c, s, d)) => {
                self.metrics.recoveries_committed += 1;
                self.index_instance(inst, c);
                self.broadcast_commit(inst, c, s, d, net, rng);
                self.try_execute(net);
            }
            Some(RecDecision::RunAccept(c, s, d)) => {
                self.index_instance(inst, c);
                for p in 0..self.num_replicas as ReplicaId {
                    if p != self.id {
                        net.send(
                            self.id,
                            p,
                            Message::Accept {
                                from: self.id,
                                inst,
                                cmd: c,
                                seq: s,
                                deps: d.clone(),
                                ballot,
                            },
                            rng,
                        );
                    }
                }
            }
            Some(RecDecision::RunTryPreAccept(c, s, d)) => {
                self.metrics.try_preaccepts += 1;
                for p in 0..self.num_replicas as ReplicaId {
                    if p != self.id {
                        net.send(
                            self.id,
                            p,
                            Message::TryPreAccept {
                                from: self.id,
                                inst,
                                cmd: c,
                                seq: s,
                                deps: d.clone(),
                                ballot,
                            },
                            rng,
                        );
                    }
                }
            }
            None => {}
        }
    }

    fn on_try_preaccept(
        &mut self,
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        let mut ok = true;
        // Check if any local committed/accepted interfering instance is missing from deps
        let nkeys = self.key_index.len();
        if !matches!(cmd, Command::Noop) {
            'outer: for k in cmd.key_footprint() {
                for &oid in &self.key_index[(k as usize) % nkeys] {
                    if oid == inst {
                        continue;
                    }
                    if let Some(orec) = self.instances.get(&oid) {
                        if orec.status >= Status::PreAccepted
                            && cmd.interferes_with(&orec.cmd)
                            && !deps.contains(&oid)
                            && !orec.deps.contains(&inst)
                        {
                            ok = false;
                            break 'outer;
                        }
                    }
                }
            }
        }
        if ok {
            let rec = self
                .instances
                .entry(inst)
                .or_insert_with(|| InstanceRecord::empty(ballot));
            if rec.status < Status::Committed && rec.ballot <= ballot {
                rec.cmd = cmd;
                rec.seq = seq;
                rec.deps = deps;
                rec.ballot = ballot;
                rec.status = Status::PreAccepted;
                self.index_instance(inst, cmd);
            }
        }
        net.send(
            self.id,
            from,
            Message::TryPreAcceptOk {
                inst,
                ballot,
                ok,
            },
            rng,
        );
    }

    fn on_try_preaccept_ok(
        &mut self,
        inst: InstanceId,
        ballot: Ballot,
        ok: bool,
        net: &mut Network,
        rng: &mut ChaCha8Rng,
    ) {
        let next_accept: Option<(Command, u32, Deps)> = {
            let Some(rec) = self.instances.get_mut(&inst) else {
                return;
            };
            if !rec.recovery_active || rec.ballot != ballot || rec.status >= Status::Accepted {
                return;
            }
            if ok {
                rec.try_preaccept_oks += 1;
            } else {
                rec.try_preaccept_nacks += 1;
            }
            if rec.try_preaccept_oks as usize >= self.slow_quorum {
                rec.status = Status::Accepted;
                rec.accept_oks.clear();
                Some((rec.cmd, rec.seq, rec.deps.clone()))
            } else if rec.try_preaccept_nacks as usize >= 1
                && (rec.try_preaccept_oks + rec.try_preaccept_nacks) as usize >= self.slow_quorum
            {
                // Conflict detected during TryPreAccept -> safely commit Noop via Paxos-Accept
                rec.cmd = Command::Noop;
                rec.seq = 0;
                rec.deps.clear();
                rec.status = Status::Accepted;
                rec.accept_oks.clear();
                Some((Command::Noop, 0, SmallVec::new()))
            } else {
                None
            }
        };

        if let Some((c, s, d)) = next_accept {
            for p in 0..self.num_replicas as ReplicaId {
                if p != self.id {
                    net.send(
                        self.id,
                        p,
                        Message::Accept {
                            from: self.id,
                            inst,
                            cmd: c,
                            seq: s,
                            deps: d.clone(),
                            ballot,
                        },
                        rng,
                    );
                }
            }
        }
    }
}
