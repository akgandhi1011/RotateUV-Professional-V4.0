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
            const int start=junctions[mask(signs0)];
            const int goal=junctions[mask(signs1)];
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
    result=std::move(candidate);
    return true;
}
