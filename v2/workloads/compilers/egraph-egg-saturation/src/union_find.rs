//! Path-compressing Union-Find over compact `Id(u32)` e-class identifiers.

#[derive(Debug, Copy, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Id(pub u32);

impl Id {
    #[inline]
    pub fn index(self) -> usize {
        self.0 as usize
    }
}

#[derive(Clone, Debug, Default)]
pub struct UnionFind {
    parents: Vec<Id>,
}

impl UnionFind {
    pub fn new() -> Self {
        Self {
            parents: Vec::with_capacity(256),
        }
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.parents.len()
    }

    #[inline]
    pub fn make_set(&mut self) -> Id {
        let id = Id(self.parents.len() as u32);
        self.parents.push(id);
        id
    }

    #[inline]
    pub fn find(&self, mut current: Id) -> Id {
        while current != self.parents[current.index()] {
            current = self.parents[current.index()];
        }
        current
    }

    #[inline]
    pub fn find_mut(&mut self, mut current: Id) -> Id {
        let mut root = current;
        while root != self.parents[root.index()] {
            root = self.parents[root.index()];
        }
        while current != root {
            let next = self.parents[current.index()];
            self.parents[current.index()] = root;
            current = next;
        }
        root
    }

    /// Unions `root1` and `root2`, always keeping the smaller Id as canonical leader
    /// for deterministic iteration order. Returns `(leader, absorbed)`.
    #[inline]
    pub fn union(&mut self, id1: Id, id2: Id) -> (Id, Id) {
        let r1 = self.find_mut(id1);
        let r2 = self.find_mut(id2);
        if r1 == r2 {
            return (r1, r2);
        }
        if r1.0 < r2.0 {
            self.parents[r2.index()] = r1;
            (r1, r2)
        } else {
            self.parents[r1.index()] = r2;
            (r2, r1)
        }
    }
}
