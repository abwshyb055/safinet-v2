export const demoData = {
  admin: { id:'demo-admin', name:'مدير النظام', role:'admin', roleLabel:'الإدارة' },
  agent: { id:'demo-agent', name:'وكيل تجريبي', role:'agent', roleLabel:'وكيل' },
  pos: { id:'demo-pos', name:'نقطة بيع تجريبية', role:'pos', roleLabel:'نقطة بيع' },
  stats: { sales: 128450, salesCount: 247, cards: 1860, agents: 18, pos: 94, commission: 6422.5 },
  networks: [{id:'n1',name:'الصديق نت - عدن',governorate:'عدن',city:'عدن',district:'المنصورة',address:'',status:'active'}],
  packages: [
    {id:'p1',agent_id:'a1',name:'باقة 4 ميجا',customer_price:500,seller_price:450,available:420,active:true},
    {id:'p2',agent_id:'a1',name:'باقة 8 ميجا',customer_price:1000,seller_price:900,available:315,active:true},
    {id:'p3',agent_id:'a2',name:'باقة يوم كامل',customer_price:1500,seller_price:1350,available:186,active:true},
    {id:'p4',agent_id:'a3',name:'باقة أسبوع',customer_price:5000,seller_price:4500,available:92,active:true}
  ],
  agents: [
    {id:'a1',name:'وكيل المدينة',phone:'770000001',city:'عدن',balance:42800,status:'active',sales:36500},
    {id:'a2',name:'وكيل المعلا',phone:'770000002',city:'عدن',balance:31500,status:'active',sales:28400},
    {id:'a3',name:'وكيل الشيخ عثمان',phone:'770000003',city:'عدن',balance:18200,status:'active',sales:19600}
  ],
  points: [
    {id:'s1',name:'بقالة النور',phone:'771111111',city:'عدن',address:'المنصورة',agent_id:'demo-agent',balance:12500,status:'linked'},
    {id:'s2',name:'مركز الأمل',phone:'772222222',city:'عدن',address:'المعلا',agent_id:'demo-agent',balance:8400,status:'linked'},
    {id:'s3',name:'تموينات الخير',phone:'773333333',city:'لحج',address:'الحوطة',agent_id:null,balance:0,status:'unlinked'}
  ],
  sales: [
    {id:'S-1025',date:'2026-12-29T09:40:00',package:'باقة 8 ميجا',qty:12,total:10800,commission_rate:5,commission:540,status:'completed',seller:'بقالة النور'},
    {id:'S-1024',date:'2026-12-29T08:15:00',package:'باقة 4 ميجا',qty:20,total:9000,commission_rate:5,commission:450,status:'completed',seller:'مركز الأمل'},
    {id:'S-1023',date:'2026-12-28T20:20:00',package:'باقة يوم كامل',qty:5,total:6750,commission_rate:5,commission:337.5,status:'completed',seller:'بقالة النور'}
  ],
  wallets: [
    {id:'w-central',owner_id:null,wallet_type:'central',balance:6422.5,currency:'YER'},
    {id:'w-agent-demo',owner_id:'demo-agent',wallet_type:'agent',balance:42800,currency:'YER'},
    {id:'w-agent-a1',owner_id:'a1',wallet_type:'agent',balance:42800,currency:'YER'},
    {id:'w-agent-a2',owner_id:'a2',wallet_type:'agent',balance:31500,currency:'YER'},
    {id:'w-agent-a3',owner_id:'a3',wallet_type:'agent',balance:18200,currency:'YER'},
    {id:'w-pos-s1',owner_id:'s1',wallet_type:'pos',balance:12500,currency:'YER'}
  ],
  ledger: [
    {id:'L-1',wallet_id:'w-central',date:'2026-12-29T09:40:00',description:'عمولة بيع S-1025',type:'commission',amount:540},
    {id:'L-2',wallet_id:'w-agent-demo',date:'2026-12-29T08:15:00',description:'صافي مستحقات بيع كروت لمركز الأمل',type:'sale_credit',amount:8550},
    {id:'L-3',wallet_id:'w-agent-demo',date:'2026-12-28T18:00:00',description:'تحصيل نقدي من نقطة بيع',type:'deposit_cash',amount:10000}
  ],
  deposits: [
    {id:'d-demo-1',agent_id:'demo-agent',pos_id:'s1',amount:10000,deposit_type:'cash',created_by:'demo-agent',created_at:'2026-12-28T18:00:00',reversed_at:null,edited_at:null}
  ],
  debts: [
    {id:'debt-demo-1',agent_id:'demo-agent',pos_id:'s2',amount:5000,settled_amount:1500,reversed_at:null,created_at:'2026-12-27T12:00:00'}
  ],
  closings: [],
  commissionRate: 5
};
