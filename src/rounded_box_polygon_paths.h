// Topology-preserving rounded-box path candidate for n-gon OBJ input.
// The MAXScript can export original Unwrap geometry face loops, preserving
// polygon boundaries and vertex numbering.  We route 12 complete fillet
// mid-lines ONLY along real polygon boundary edges, avoiding non-selectable
// tessellation diagonals. This function is deliberately not entered by
// historical triangle-only OBJ callers.
static bool ruvTryPolygonBoundaryPaths(const ObjMesh&m,const MeshTopo&t,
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
