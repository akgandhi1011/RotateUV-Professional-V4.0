// Option A: unchanged geometry, native-polygon-edge six-panel unwrap.
// Recognize actual closed feature loops around both rounded caps, lock every
// seam on each cap to ONE ring, and connect both rings via four continuous
// fillet columns. This removes the odd/even zigzags introduced when independent
// Dijkstra searches are allowed to change fillet rings at corners.
//
// Conservative: requires a long straight body, two planar cap rings and four
// native-edge longitudinal paths. Everything is checked transactionally. A
// non-extruded, skewed, open, or irregular object falls through to the prior
// general solver rather than receiving invented cuts. No new mesh vertices.
static bool ruvTryRingLockedNativePaths(const ObjMesh&m,const MeshTopo&t,
    const std::vector<int>&component,const RUVSurfaceReport&rep,
    std::set<EdgeKey>&result)
{
    if(!m.hasNgons || !rep.roundedBox || component.empty()) return false;
    const size_t nv=m.vertices.size();
    std::vector<unsigned char> used(nv,0);
    for(int f:component)for(const auto&corner:m.faces[f].c)used[corner.v-1]=1;

    std::array<std::vector<double>,3> coord;
    std::array<double,3> low,high,mid,span;
    for(int a=0;a<3;++a){
        coord[a].resize(nv);
        low[a]=std::numeric_limits<double>::infinity();
        high[a]=-low[a];
        for(size_t v=0;v<nv;++v)if(used[v]){
            const double d=dot(m.vertices[v],rep.axes[a]);
            coord[a][v]=d;
            low[a]=std::min(low[a],d);high[a]=std::max(high[a],d);
        }
        if(!std::isfinite(low[a])||high[a]<=low[a])return false;
        mid[a]=0.5*(low[a]+high[a]);span[a]=high[a]-low[a];
        for(size_t v=0;v<nv;++v)if(used[v])coord[a][v]-=mid[a];
        low[a]-=mid[a]; high[a]-=mid[a];
    }
    const double scale=std::max({span[0],span[1],span[2]});
    // A ChamferBox is formed by sweeping complete cross-section rings along
    // its structural extrusion axis.  The shortest bounding-box dimension is
    // NOT necessarily that axis (e.g. a tall, narrow user ChamferBox).  Each
    // other axis may have two polygon cycles at its planar cap shoulders, but
    // only the extrusion axis has a whole *sequence* of complete cycles through
    // both fillets.  Recognize that topological evidence before choosing the
    // cap axis.  Merely selecting the shortest axis can give six valid charts
    // with seam loops on the wrong faces, so the old disk check missed it.
    //
    // Count only native-edge simple cycles that span BOTH transverse box
    // extents.  Their existence and number do not depend on an odd/even
    // middle fillet segment.  The old shortest-span rule is a deterministic
    // tie-break for N=1 (or genuinely ambiguous geometry), retaining the
    // established low-segment layout.
    auto completeCrossSectionCycles=[&](int candidate)->int {
        const int a=(candidate+1)%3, b=(candidate+2)%3;
        const double tol=std::max(scale*0.00012,span[candidate]*1.e-7);
        std::vector<std::vector<int>> planar(nv);
        for(const auto&e:m.sourceEdges){
            const int x=e.first-1, y=e.second-1;
            if(x<0||y<0||(size_t)x>=nv||(size_t)y>=nv||!used[x]||!used[y])continue;
            if(std::abs(coord[candidate][x]-coord[candidate][y])<=tol){
                planar[x].push_back(y);planar[y].push_back(x);
            }
        }
        std::vector<unsigned char> seen(nv,0);
        int complete=0;
        for(size_t seed=0;seed<nv;++seed){
            if(!used[seed]||seen[seed]||planar[seed].size()!=2)continue;
            std::queue<int> q;q.push((int)seed);seen[seed]=1;
            size_t count=0;bool simple=true;
            double stationLo=1.e100,stationHi=-1.e100;
            double alo=1.e100,ahi=-1.e100,blo=1.e100,bhi=-1.e100;
            while(!q.empty()){
                const int v=q.front();q.pop();++count;
                if(planar[v].size()!=2)simple=false;
                stationLo=std::min(stationLo,coord[candidate][v]);
                stationHi=std::max(stationHi,coord[candidate][v]);
                alo=std::min(alo,coord[a][v]);ahi=std::max(ahi,coord[a][v]);
                blo=std::min(blo,coord[b][v]);bhi=std::max(bhi,coord[b][v]);
                for(int next:planar[v])if(!seen[next]){
                    seen[next]=1;q.push(next);
                }
            }
            if(simple&&count>=8&&stationHi-stationLo<=tol*1.8&&
               ahi-alo>=span[a]*0.65 && bhi-blo>=span[b]*0.65)++complete;
        }
        return complete;
    };
    const int shortestAxis=(span[0]<=span[1] && span[0]<=span[2])?0:
                           ((span[1]<=span[2])?1:2);
    int axis=shortestAxis;
    int bestRingCount=completeCrossSectionCycles(axis);
    for(int a=0;a<3;++a)if(a!=axis){
        const int rings=completeCrossSectionCycles(a);
        if(rings>bestRingCount){bestRingCount=rings;axis=a;}
    }
    if(axis!=shortestAxis)
        diag("rounded-box: structural extrusion axis chosen by " +
             std::to_string(bestRingCount) + " complete native cross-section cycles");
    const int u=(axis+1)%3, w=(axis+2)%3;
    const double at=std::max(scale*0.00012,span[axis]*1.e-7);

    // Recover the two straight-body stations from the actual long extrusion
    // edges. This provides the fillet radius/phase without counting segments.
    double axialLength=-1.0,bodyHi=0.0,bodyLo=0.0;
    for(const auto&e:m.sourceEdges){
        const int a=e.first-1,b=e.second-1;
        if(a<0 || b<0 || (size_t)a>=nv ||(size_t)b>=nv ||!used[a]||!used[b])continue;
        const double da=std::abs(coord[axis][a]-coord[axis][b]);
        const double lateral=std::hypot(coord[u][a]-coord[u][b],
                                        coord[w][a]-coord[w][b]);
        if(da<span[axis]*0.35 || lateral>da*0.03)continue;
        if(da>axialLength){
            axialLength=da;
            bodyHi=std::max(coord[axis][a],coord[axis][b]);
            bodyLo=std::min(coord[axis][a],coord[axis][b]);
        }
    }
    if(axialLength<0)return false;
    const double rHi=high[axis]-bodyHi,rLo=bodyLo-low[axis];
    if(rHi<scale*1.e-4 || rLo<scale*1.e-4)return false;
    if(rHi>span[axis]*0.45 || rLo>span[axis]*0.45)return false;

    // The maximum transverse extent of the flat cap polygon identifies the
    // inner rectangle. Every rounded cross-section lies outside this core.
    std::array<double,2> core={0.,0.};
    int capCount=0;
    for(size_t v=0;v<nv;++v)if(used[v]&&
           std::abs(coord[axis][v]-high[axis])<=at){
        core[0]=std::max(core[0],std::abs(coord[u][v]));
        core[1]=std::max(core[1],std::abs(coord[w][v]));
        ++capCount;
    }
    if(capCount<4 || core[0]<scale*0.01 || core[1]<scale*0.01)return false;

    // A native ring is a simple connected polygon-edge cycle contained in one
    // axial plane. Mesh triangulation diagonals are never considered here.
    std::vector<std::vector<int>> horizontal(nv);
    for(const auto&e:m.sourceEdges){
        const int a=e.first-1,b=e.second-1;
        if(a<0 || b<0 || (size_t)a>=nv || (size_t)b>=nv || !used[a]||!used[b])continue;
        if(std::abs(coord[axis][a]-coord[axis][b])<=at){
            horizontal[a].push_back(b);
            horizontal[b].push_back(a);
        }
    }
    struct Ring {
        double level=0.,theta=0.;
        std::vector<int> verts;
        std::set<EdgeKey> edges;
    };
    std::vector<Ring> rings;
    std::vector<unsigned char> visited(nv,0);
    for(size_t seed=0;seed<nv;++seed)if(used[seed] && !visited[seed]
                                          && horizontal[seed].size()==2){
        std::queue<int> q;
        q.push((int)seed);visited[seed]=1;
        std::vector<int> group;
        double gl=std::numeric_limits<double>::infinity(),gh=-gl;
        bool simple=true;
        while(!q.empty()){
            const int a=q.front();q.pop();group.push_back(a);
            gl=std::min(gl,coord[axis][a]);gh=std::max(gh,coord[axis][a]);
            if(horizontal[a].size()!=2)simple=false;
            for(int b:horizontal[a])if(!visited[b]){
                visited[b]=1;q.push(b);
            }
        }
        if(!simple||group.size()<8 || gh-gl>at*1.8)continue;
        // Reject a small isolated cap ornament: the loop must go around both
        // complete transverse dimensions to form a true panel boundary.
        double ulo=1.e100,uhi=-1.e100,wlo=1.e100,whi=-1.e100;
        Ring ring;ring.verts=group;ring.level=0.5*(gl+gh);
        for(int a:group){
            ulo=std::min(ulo,coord[u][a]);uhi=std::max(uhi,coord[u][a]);
            wlo=std::min(wlo,coord[w][a]);whi=std::max(whi,coord[w][a]);
            for(int b:horizontal[a])ring.edges.insert(EdgeKey(a+1,b+1));
        }
        if(uhi-ulo<span[u]*0.65 || whi-wlo<span[w]*0.65)continue;
        rings.push_back(std::move(ring));
    }
    if(rings.size()<2)return false;

    // Choose a matched pair of loops as close as the tessellation permits to
    // 45 degrees through the cap fillet. With odd N there is no 45-degree
    // mesh edge; deterministic tie breaking favours the body-facing ring.
    constexpr double PI=3.14159265358979323846, IDEAL=PI/4.0;
    int topIdx=-1, botIdx=-1;
    double topScore=1e100,botScore=1e100;
    for(size_t i=0;i<rings.size();++i){
        auto &r=rings[i];
        if(r.level>=bodyHi-at && r.level<=high[axis]+at){
            const double s=clampd((r.level-bodyHi)/rHi,0.,1.);
            r.theta=std::asin(s);
            const double score=std::abs(r.theta-IDEAL)+0.018*r.theta;
            if(score<topScore){topScore=score;topIdx=(int)i;}
        }
        if(r.level<=bodyLo+at && r.level>=low[axis]-at){
            const double s=clampd((bodyLo-r.level)/rLo,0.,1.);
            const double theta=std::asin(s);
            const double score=std::abs(theta-IDEAL)+0.018*theta;
            if(score<botScore){botScore=score;botIdx=(int)i;}
        }
    }
    if(topIdx<0||botIdx<0||topIdx==botIdx)return false;
    const Ring &top=rings[topIdx],&bottom=rings[botIdx];
    if(top.verts.size()!=bottom.verts.size())return false;

    // For every geometric corner, select the SAME fillet column in both
    // rings; each candidate is scored by its curvature phase. For even N,
    // the exact 45-degree column wins. For odd N, one adjacent native-edge
    // column wins deterministically on both caps and on all corresponding
    // corners. Never create an edge across a quad just to hit 45 degrees.
    std::vector<std::vector<std::pair<int,double>>> cornerTop(4),cornerBottom(4);
    auto collect=[&](const Ring&r,
                     std::vector<std::vector<std::pair<int,double>>>&out){
        for(int v:r.verts){
            const int su=coord[u][v]>=0.?1:-1,sw=coord[w][v]>=0.?1:-1;
            const int idx=(su>0?1:0)|(sw>0?2:0);
            const double du=su*coord[u][v]-core[0];
            const double dw=sw*coord[w][v]-core[1];
            if(du<-at*2||dw<-at*2)continue;
            const double du0=std::max(0.,du),dw0=std::max(0.,dw);
            if(std::hypot(du0,dw0)<std::min(rHi,rLo)*0.15)continue;
            const double phase=std::atan2(dw0,du0);
            out[idx].push_back({v,phase});
        }
    };
    collect(top,cornerTop);collect(bottom,cornerBottom);

    // Source-edge adjacency is the *only* admissible routing graph.
    std::vector<std::vector<int>> edges(nv);
    for(const auto &e:m.sourceEdges){
        int a=e.first-1,b=e.second-1;
        if(a>=0&&b>=0&&(size_t)a<nv&&(size_t)b<nv&&used[a]&&used[b]){
            edges[a].push_back(b);edges[b].push_back(a);
        }
    }
    std::set<EdgeKey> candidate=top.edges;
    candidate.insert(bottom.edges.begin(),bottom.edges.end());
    const double verticalTol=std::max(scale*1.e-9,at*0.035);
    const bool preferSmallPhase=core[0]>core[1];
    for(int ci=0;ci<4;++ci){
        const auto &A=cornerTop[ci],&B=cornerBottom[ci];
        if(A.empty()||B.empty())return false;
        double best=1e100,chosenPhi=0.;int start=-1,goal=-1;
        for(const auto&a:A)for(const auto&b:B){
            const double mismatch=std::abs(a.second-b.second);
            if(mismatch>0.025)continue;
            const double bias=(preferSmallPhase?1.:-1.)*0.0015;
            const double sc=std::abs(a.second-IDEAL)+
                std::abs(b.second-IDEAL)+6.*mismatch+bias*(a.second+b.second);
            if(sc<best-1.e-12 ||(std::abs(sc-best)<=1.e-12 &&
                (start<0||std::make_pair(a.first,b.first)<std::make_pair(start,goal)))){
                best=sc;start=a.first;goal=b.first;
                chosenPhi=0.5*(a.second+b.second);
            }
        }
        if(start<0)return false;
        // Estimate one discrete arc step, then stay within a quarter of it:
        // switching to the neighbouring fillet lane is NOT permitted.
        double nearest=PI/2.;
        for(const auto&a:A)if(a.first!=start)
            nearest=std::min(nearest,std::abs(a.second-chosenPhi));
        const double angleTol=clampd(nearest*0.30,0.008,0.20);
        const int su=(ci&1)?1:-1,sw=(ci&2)?1:-1;
        auto vertexPhase=[&](int vertex,double &phi)->bool{
            if(su*coord[u][vertex]<core[0]-at*2 ||
               sw*coord[w][vertex]<core[1]-at*2)return false;
            const double a=std::max(0.,su*coord[u][vertex]-core[0]);
            const double b=std::max(0.,sw*coord[w][vertex]-core[1]);
            if(std::hypot(a,b)<std::min(rHi,rLo)*0.15)return false;
            phi=std::atan2(b,a);
            return std::abs(phi-chosenPhi)<angleTol;
        };
        using Q=std::pair<double,int>;
        std::priority_queue<Q,std::vector<Q>,std::greater<Q>> pq;
        std::vector<double> costs(nv,std::numeric_limits<double>::infinity());
        std::vector<int> parent(nv,-1);
        costs[start]=0.;pq.push({0.,start});
        while(!pq.empty()){
            const Q cur=pq.top();pq.pop();
            const int v=cur.second;
            if(cur.first>costs[v]+1.e-12)continue;
            if(v==goal)break;
            for(int other:edges[v]){
                if(coord[axis][other]>=coord[axis][v]-verticalTol)continue;
                double ph=0.;
                if(!vertexPhase(other,ph))continue;
                const double step=len(m.vertices[other]-m.vertices[v]);
                const double nd=cur.first+step*(1.+0.15*std::pow(
                    (ph-chosenPhi)/std::max(angleTol,1.e-9),2));
                if(nd<costs[other]-1.e-12){
                    costs[other]=nd;parent[other]=v;pq.push({nd,other});
                }
            }
        }
        if(!std::isfinite(costs[goal]))return false;
        int v=goal;size_t steps=0;
        while(v!=start){
            if(++steps>nv ||parent[v]<0)return false;
            candidate.insert(EdgeKey(v+1,parent[v]+1));v=parent[v];
        }
    }

    // Topological acceptance is mandatory, not a preference score. Every cut
    // must exist in the native Editable Poly edge graph; the six resulting
    // regions must each be connected topological disks.
    for(const auto&e:candidate)
        if(!m.sourceEdges.count(std::make_pair(e.a,e.b)))return false;
    const std::unordered_set<int> rf(component.begin(),component.end());
    const auto charts=faceRegionsAfterCuts(m,t,rf,candidate);
    if(charts.size()!=6)return false;
    for(const auto&chart:charts){
        long long chi=0;int loops=0;
        regionCutTopology(m,t,chart,candidate,chi,loops);
        if(chi!=1||loops!=1)return false;
    }
    result=std::move(candidate);
    diag("rounded-box: Option A locked two complete native cap loops and "
         "four continuous fillet columns, cuts="+std::to_string(result.size()));
    return true;
}

// Topology-preserving rounded-box path candidate for n-gon OBJ input.
// The MAXScript can export original Unwrap geometry face loops, preserving
// polygon boundaries and vertex numbering.  We route 12 complete fillet
// mid-lines ONLY along real polygon boundary edges, avoiding non-selectable
// tessellation diagonals. This function is deliberately not entered by
// historical triangle-only OBJ callers.
static bool ruvTryLegacyPolygonBoundaryPaths(const ObjMesh&m,const MeshTopo&t,
    const std::vector<int>&component,const RUVSurfaceReport&rep,
    std::set<EdgeKey>&result)
{
    if(!m.hasNgons || !rep.roundedBox) return false;
    const size_t nv=m.vertices.size();
    std::vector<char> used(nv,0);
    std::vector<Vec3> vn(nv);
    for(int f:component){
        const Vec3 n=t.faceNormal[f]*t.faceArea[f];
        for(const auto&c:m.faces[f].c){used[c.v-1]=1;vn[c.v-1]=vn[c.v-1]+n;}
    }
    for(size_t i=0;i<nv;++i)vn[i]=norm(vn[i]);
    std::array<std::vector<double>,3> coord;
    for(int a=0;a<3;++a){
        coord[a].resize(nv);
        double lo=std::numeric_limits<double>::max();
        double hi=-lo;
        for(size_t i=0;i<nv;++i)if(used[i]){
            const double d=dot(m.vertices[i],rep.axes[a]);
            coord[a][i]=d;
            lo=std::min(lo,d);hi=std::max(hi,d);
        }
        const double middle=(lo+hi)*0.5;
        for(size_t i=0;i<nv;++i)if(used[i])coord[a][i]-=middle;
    }
    // Select one reproducible junction in each octant. Normal-derived
    // junctions are invariant to rotation and scale. Ambiguous coarse corner
    // sampling is subsequently verified by six-disk topology gating.
    std::array<int,8> junctions; junctions.fill(-1);
    for(int mask=0;mask<8;++mask){
        double best=-1e100;
        const int signs[3]={(mask&1)?1:-1,(mask&2)?1:-1,(mask&4)?1:-1};
        const Vec3 target=norm(rep.axes[0]*(double)signs[0]+
                              rep.axes[1]*(double)signs[1]+
                              rep.axes[2]*(double)signs[2]);
        for(size_t v=0;v<nv;++v)if(used[v]){
            if(coord[0][v]*signs[0]<=0 ||coord[1][v]*signs[1]<=0 ||
               coord[2][v]*signs[2]<=0)continue;
            const double score=dot(vn[v],target);
            if(score>best+1e-12 || (std::abs(score-best)<=1e-12 && 
               (junctions[mask]<0 || (int)v<junctions[mask]))) {
                best=score;junctions[mask]=(int)v;
            }
        }
        if(junctions[mask]<0)return false;
    }
    // V4.0.2: align opposite cube-junctions to the SAME native polygon column
    // along the shortest intrinsic box axis.  Area-weighted vertex normals can
    // choose neighboring corners on the two rims independently; the previous
    // routine then routed a zigzag through an extra fillet lane (visible even
    // when both resulting UV charts are valid disks). This step pairs the two
    // rims geometrically. No fixed vertex indices, no per-segment angles.
    // The unpaired candidate remains available for transactional rollback.
    const std::array<int,8> originalJunctions=junctions;
    std::array<double,3> span{};
    for(int a=0;a<3;++a){
        double low=std::numeric_limits<double>::max(), high=-low;
        for(size_t v=0;v<nv;++v)if(used[v]){
            low=std::min(low,coord[a][v]);high=std::max(high,coord[a][v]);
        }
        span[a]=high-low;
    }
    int crossAxis=0;
    for(int a=1;a<3;++a)if(span[a]<span[crossAxis])crossAxis=a;
    const int transverse0=(crossAxis+1)%3,transverse1=(crossAxis+2)%3;
    std::vector<std::vector<int>> ringNeighbors(nv);
    for(const auto &edge:m.sourceEdges){
        const int u=edge.first-1,v=edge.second-1;
        if(u>=0&&v>=0&&(size_t)u<nv&&(size_t)v<nv&&used[u]&&used[v]){
            ringNeighbors[u].push_back(v);ringNeighbors[v].push_back(u);
        }
    }
    const auto octMask=[](const int signs[3]){
        return (signs[0]>0?1:0)|(signs[1]>0?2:0)|(signs[2]>0?4:0);
    };
    const double overallScale=std::max({span[0],span[1],span[2]});
    const double axialTolerance=overallScale*0.0008;
    const double transverseTolerance=overallScale*0.0008;
    const int favoredAxis=span[transverse0]<=span[transverse1]?transverse0:transverse1;
    auto nearJunction=[&](int origin,int mask){
        std::vector<std::pair<int,int>> out;
        std::queue<std::pair<int,int>> q;
        std::vector<char> visited(nv,0);
        q.push({origin,0});visited[origin]=1;
        while(!q.empty()){
            const auto curr=q.front();q.pop();
            const int v=curr.first,dist=curr.second;
            bool correctOctant=true;
            for(int a=0;a<3;++a){
                const int sign=(mask&(1<<a))?1:-1;
                if(coord[a][v]*sign<=0){correctOctant=false;break;}
            }
            if(correctOctant&&std::abs(coord[crossAxis][v]-coord[crossAxis][origin])<=axialTolerance)
                out.push_back(curr);
            if(dist>=2)continue;
            for(int next:ringNeighbors[v])if(!visited[next]){
                visited[next]=1;q.push({next,dist+1});
            }
        }
        return out;
    };
    bool anyAligned=false;
    for(int sj=-1;sj<=1;sj+=2) for(int sk=-1;sk<=1;sk+=2){
        int sa[3]={-1,-1,-1},sb[3]={-1,-1,-1};
        sa[crossAxis]=-1;sb[crossAxis]=1;
        sa[transverse0]=sb[transverse0]=sj;
        sa[transverse1]=sb[transverse1]=sk;
        const int ma=octMask(sa),mb=octMask(sb);
        const auto ca=nearJunction(junctions[ma],ma);
        const auto cb=nearJunction(junctions[mb],mb);
        double best=std::numeric_limits<double>::infinity();
        int bestA=-1,bestB=-1;
        for(const auto &aa:ca) for(const auto &bb:cb){
            const int u=aa.first,v=bb.first;
            const double dev0=std::abs(coord[transverse0][u]-coord[transverse0][v]);
            const double dev1=std::abs(coord[transverse1][u]-coord[transverse1][v]);
            if(dev0>transverseTolerance||dev1>transverseTolerance)continue;
            const Vec3 targetA=norm(rep.axes[0]*(double)sa[0]+rep.axes[1]*(double)sa[1]+rep.axes[2]*(double)sa[2]);
            const Vec3 targetB=norm(rep.axes[0]*(double)sb[0]+rep.axes[1]*(double)sb[1]+rep.axes[2]*(double)sb[2]);
            // Preserve plausible corner-phase: approximate equal curvature in
            // both transverse normals, with a mild deterministic preference
            // toward the narrower primary panel for a stable tie break.
            const double na=std::abs(dot(vn[u],rep.axes[transverse0]));
            const double nb=std::abs(dot(vn[u],rep.axes[transverse1]));
            const double fav=std::abs(dot(vn[u],rep.axes[favoredAxis]));
            const double score=double(aa.second+bb.second)*0.015+
                    30.0*(dev0+dev1)/std::max(overallScale,1e-15)+
                    0.30*(std::abs(na-nb))-
                    0.10*fav+
                    0.03*(2.0-dot(vn[u],targetA)-dot(vn[v],targetB));
            if(score<best-1e-10 || (std::abs(score-best)<=1e-10 &&
               (bestA<0||std::make_pair(u,v)<std::make_pair(bestA,bestB)))){
                best=score;bestA=u;bestB=v;
            }
        }
        if(bestA>=0&&bestB>=0){
            anyAligned |= bestA!=junctions[ma]||bestB!=junctions[mb];
            junctions[ma]=bestA;junctions[mb]=bestB;
        }
    }
    if(anyAligned)diag("rounded-box: align opposite fillet junction columns");
    // Connectivity uses original face-boundary edges only. A Dijkstra path
    // is guided by the accumulated smooth vertex normal rather than individual
    // triangle dihedral angles; all 12 fillet paths meet at shared junctions.
    struct Arc {int v;double length;};
    std::vector<std::vector<Arc>> adj(nv);
    for(const auto &e:m.sourceEdges){
        const int a=e.first-1,b=e.second-1;
        if(a<0||b<0||(size_t)a>=nv||(size_t)b>=nv || !used[a] || !used[b])continue;
        const double elen=len(m.vertices[a]-m.vertices[b]);
        adj[a].push_back({b,elen});adj[b].push_back({a,elen});
    }
    // Always retain the original, accepted feature path as a fallback.
    // A paired-column candidate is committed only when it is topologically
    // valid and removes detours without increasing physical seam length.
    auto buildNetwork=[&](const std::array<int,8>&chosen,
                          std::set<EdgeKey>&accepted)->bool {
    std::set<EdgeKey> candidate;
    for(int axis=0;axis<3;++axis){
        const int j=(axis+1)%3,k=(axis+2)%3;
        for(int sj=-1;sj<=1;sj+=2) for(int sk=-1;sk<=1;sk+=2){
            int signs0[3]={-1,-1,-1},signs1[3]={-1,-1,-1};
            signs0[axis]=-1;signs1[axis]=1;
            signs0[j]=signs1[j]=sj;signs0[k]=signs1[k]=sk;
            auto mask=[](const int s[3])->int{
                return (s[0]>0?1:0)|(s[1]>0?2:0)|(s[2]>0?4:0);
            };
            const int start=chosen[mask(signs0)];
            const int goal=chosen[mask(signs1)];
            std::vector<double> penalty(nv,1e100);
            for(size_t v=0;v<nv;++v)if(used[v] &&
              coord[j][v]*sj>0 && coord[k][v]*sk>0){
                const double nj=(double)sj*dot(vn[v],rep.axes[j]);
                const double nk=(double)sk*dot(vn[v],rep.axes[k]);
                const double ni=std::abs(dot(vn[v],rep.axes[axis]));
                const double dj=std::min(0.0,nj),dk=std::min(0.0,nk);
                penalty[v]=1.0+18.0*(nj-nk)*(nj-nk)+
                       20.0*(dj*dj+dk*dk)+6.0*ni*ni;
            }
            using QItem=std::pair<double,int>;
            std::priority_queue<QItem,std::vector<QItem>,std::greater<QItem>> pq;
            std::vector<double> cost(nv,std::numeric_limits<double>::infinity());
            std::vector<int> parent(nv,-1);
            if(!std::isfinite(penalty[start])||!std::isfinite(penalty[goal]))return false;
            cost[start]=0.;pq.push({0.,start});
            while(!pq.empty()){
                auto cur=pq.top();pq.pop();
                const int u=cur.second;
                if(cur.first>cost[u]+1e-11)continue;
                if(u==goal)break;
                for(const Arc &arc:adj[u]){
                    const int v=arc.v;
                    if(!std::isfinite(penalty[v]))continue;
                    const double nd=cur.first+arc.length*0.5*(penalty[u]+penalty[v]);
                    if(nd<cost[v]-1e-11){
                        cost[v]=nd;parent[v]=u;pq.push({nd,v});
                    }
                }
            }
            if(!std::isfinite(cost[goal]))return false;
            int cur=goal;
            while(cur!=start){
                const int pr=parent[cur];
                if(pr<0)return false;
                candidate.insert(EdgeKey(pr+1,cur+1));cur=pr;
            }
        }
    }
    // Transactional acceptance: all edges must physically exist on polygon
    // boundaries, with exactly six connected disk regions, not just six labels.
    for(const auto&e:candidate)if(!m.sourceEdges.count({e.a,e.b}))return false;
    const std::unordered_set<int> cf(component.begin(),component.end());
    const auto charts=faceRegionsAfterCuts(m,t,cf,candidate);
    if(charts.size()!=6)return false;
    for(const auto&ch:charts){
        long long chi=0;int loops=0;
        regionCutTopology(m,t,ch,candidate,chi,loops);
        if(chi!=1 || loops!=1)return false;
    }
    accepted=std::move(candidate);
    return true;
    };
    std::set<EdgeKey> originalCuts;
    if(!buildNetwork(originalJunctions,originalCuts))return false;
    if(anyAligned){
        std::set<EdgeKey> alignedCuts;
        if(buildNetwork(junctions,alignedCuts) && alignedCuts.size()<originalCuts.size()){
            auto physicalLength=[&](const std::set<EdgeKey>&edges)->double{
                double total=0.0;
                for(const auto&e:edges)total+=len(m.vertices[e.a-1]-m.vertices[e.b-1]);
                return total;
            };
            const double originalLength=physicalLength(originalCuts);
            const double alignedLength=physicalLength(alignedCuts);
            if(alignedLength<=originalLength*(1.0+1e-6)){
                diag("rounded-box: shortened selectable polygon seam net "+
                     std::to_string(originalCuts.size())+" -> "+
                     std::to_string(alignedCuts.size())+" cuts");
                result=std::move(alignedCuts);
                return true;
            }
        }
    }
    result=std::move(originalCuts);
    return true;
}

// Transactional Option A selection. Preserve all already-coherent historical
// layouts, especially the approved low-segment reference. Replace a layout
// only when the native ring-locked cut is demonstrably simpler in both the
// number of selectable edges and the measured physical seam length. This
// prevents even/high segment fillets from switching polygon columns while
// avoiding a rewrite of the desirable 1/3/4/6-segment seam arrangement.
static bool ruvTryPolygonBoundaryPaths(const ObjMesh&m,const MeshTopo&t,
    const std::vector<int>&component,const RUVSurfaceReport&rep,
    std::set<EdgeKey>&result)
{
    std::set<EdgeKey>ringCuts,legacyCuts;
    const bool ringOK=ruvTryRingLockedNativePaths(m,t,component,rep,ringCuts);
    const bool legacyOK=ruvTryLegacyPolygonBoundaryPaths(m,t,component,rep,legacyCuts);
    if(ringOK && legacyOK){
        auto lengthOf=[&](const std::set<EdgeKey>&es)->double{
            double sum=0.;
            for(const auto&e:es)sum+=len(m.vertices[e.a-1]-m.vertices[e.b-1]);
            return sum;
        };
        if(ringCuts.size()<legacyCuts.size() &&
           lengthOf(ringCuts)<=lengthOf(legacyCuts)*(1.+1.e-6)){
            diag("rounded-box Option A accepted ring-locked net: "+
                 std::to_string(legacyCuts.size())+" -> "+
                 std::to_string(ringCuts.size())+" native cuts");
            result=std::move(ringCuts);
        }else{
            diag("rounded-box Option A retained coherent prior native net");
            result=std::move(legacyCuts);
        }
        return true;
    }
    if(ringOK){result=std::move(ringCuts);return true;}
    if(legacyOK){result=std::move(legacyCuts);return true;}
    return false;
}
