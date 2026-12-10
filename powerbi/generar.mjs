// Genera un proyecto Power BI nativo PBIP/PBIR con dos páginas y un modelo DirectQuery.
// No incluye credenciales. Cambiar el servidor al generar si SQL_PORT no es 1436.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=path.dirname(fileURLToPath(import.meta.url));
if(fs.existsSync(path.join(root,'BikeStores.SemanticModel','definition')))throw Error('Desktop guardó el modelo en TMDL. Para conservar sus cambios no se regenerará este proyecto. Usar una copia nueva de la carpeta para generar el diseño inicial.');
const servidor=process.argv[2]||'127.0.0.1,1436';
if(!/^(localhost|127\.0\.0\.1),\d{1,5}$/.test(servidor))throw Error('Indicar localhost,PUERTO.');
const schema=(type,v)=>`https://developer.microsoft.com/json-schemas/fabric/item/report/definition/${type}/${v}/schema.json`;
const write=(p,v)=>{const f=path.join(root,p);fs.mkdirSync(path.dirname(f),{recursive:true});fs.writeFileSync(f,JSON.stringify(v,null,2)+'\n')};
const report='BikeStores.Report',model='BikeStores.SemanticModel';
write('BikeStores.pbip',{version:'1.0',artifacts:[{report:{path:report}}],settings:{enableAutoRecovery:true}});
write(`${report}/definition.pbir`,{$schema:'https://developer.microsoft.com/json-schemas/fabric/item/report/definitionProperties/2.0.0/schema.json',version:'4.0',datasetReference:{byPath:{path:`../${model}`}}});
write(`${model}/definition.pbism`,{$schema:'https://developer.microsoft.com/json-schemas/fabric/item/semanticModel/definitionProperties/1.0.0/schema.json',version:'1.0',settings:{}});

const column=(name,type='string',hide=false)=>({name,dataType:type,sourceColumn:name,summarizeBy:'none',...(hide?{isHidden:true}:{}),...(type==='dateTime'?{formatString:'dd/MM/yyyy'}:{})});
const measure=(name,expression,formatString='#,##0',hidden=false)=>({name,expression,formatString,...(hidden?{isHidden:true}:{})});
const tabla=(name,vista,columns,measures)=>({name,columns,measures,partitions:[{name,mode:'directQuery',source:{type:'m',expression:[
 'let',`    Origen = Sql.Database("${servidor}", "BikeStoresDW_IntegralSSIS", [CreateNavigationProperties=false]),`,
 `    Datos = Origen{[Schema="dw", Item="${vista}"]}[Data]`,'in','    Datos']}}]});
const ventas=tabla('Ventas','vReporteVentas',[
 column('VentaKey','int64',true),column('OrdenID','int64',true),column('ProductoID','int64',true),column('Producto'),column('Marca'),column('Categoria'),column('ClienteID','int64',true),column('Cliente'),column('EmpleadoID','int64',true),column('Empleado'),column('TiendaID','int64',true),column('Tienda'),column('Estado'),column('FechaOrden','dateTime'),column('FechaRequerida','dateTime'),column('FechaEnvio','dateTime'),column('Cantidad','int64',true),column('ImporteBruto','decimal',true),column('ImporteDescuento','decimal',true),column('ImporteNeto','decimal',true)
],[measure('Ventas netas','SUM(Ventas[ImporteNeto])','#,##0.00'),measure('Ventas brutas','SUM(Ventas[ImporteBruto])','#,##0.00'),measure('Descuentos','SUM(Ventas[ImporteDescuento])','#,##0.00'),measure('Unidades vendidas','SUM(Ventas[Cantidad])'),measure('Ordenes','DISTINCTCOUNT(Ventas[OrdenID])'),measure('Lineas','COUNTROWS(Ventas)')]);
const inventario=tabla('Inventario','vReporteInventarioActual',[
 column('FechaCaptura','dateTime'),column('ProductoID','int64',true),column('Producto'),column('Marca'),column('Categoria'),column('TiendaID','int64',true),column('Tienda'),column('Cantidad','int64',true),column('CapturadoEn','dateTime',true)
],[measure('Unidades en inventario','SUM(Inventario[Cantidad])'),measure('Productos con stock','CALCULATE(DISTINCTCOUNT(Inventario[ProductoID]), KEEPFILTERS(Inventario[Cantidad] > 0))'),measure('Tiendas con stock','CALCULATE(DISTINCTCOUNT(Inventario[TiendaID]), KEEPFILTERS(Inventario[Cantidad] > 0))'),measure('Fecha de captura','FORMAT(CALCULATE(MAX(Inventario[FechaCaptura]), REMOVEFILTERS(Inventario)), "dd/MM/yyyy")','General')]);
inventario.measures.push(measure('Existencias visibles','FORMAT([Unidades en inventario], "#,##0")','General',true));
write(`${model}/model.bim`,{name:'BikeStores',compatibilityLevel:1567,model:{culture:'es-CR',defaultPowerBIDataSourceVersion:'powerBI_V3',discourageImplicitMeasures:true,tables:[ventas,inventario],annotations:[{name:'PBI_TimeIntelligenceEnabled',value:'0'}]}});

const version={visual:'2.3.0',page:'2.0.0',report:'3.0.0'};
write(`${report}/definition/version.json`,{$schema:schema('versionMetadata','1.0.0'),version:'2.0.0'});
write(`${report}/definition/report.json`,{$schema:schema('report','3.0.0'),themeCollection:{customTheme:{name:'BikeStoresTheme',reportVersionAtImport:version,type:'RegisteredResources'}},resourcePackages:[{name:'RegisteredResources',type:'RegisteredResources',items:[{name:'BikeStoresTheme',path:'BikeStoresTheme.json',type:'CustomTheme'}]}]});
write(`${report}/StaticResources/RegisteredResources/BikeStoresTheme.json`,{name:'BikeStores',dataColors:['#2563EB','#0D9488','#7C3AED','#EA580C','#0891B2','#DB2777','#64748B'],background:'#F3F6FA',foreground:'#18243B',tableAccent:'#2563EB',textClasses:{title:{fontFace:'Segoe UI Semibold',fontSize:13,color:'#18243B'},label:{fontFace:'Segoe UI',fontSize:11,color:'#475569'},callout:{fontFace:'Segoe UI Semibold',fontSize:28,color:'#18243B'}}});
write(`${report}/definition/pages/pages.json`,{$schema:schema('pagesMetadata','1.0.0'),pageOrder:['ventas','inventario'],activePageName:'ventas'});
const lit=v=>({expr:{Literal:{Value:typeof v==='boolean'?String(v):typeof v==='number'?`${v}D`:`'${v.replaceAll("'","''")}'`}}});
const fill=c=>({solid:{color:lit(c)}});
const field=(table,name,isMeasure=false)=>({[isMeasure?'Measure':'Column']:{Expression:{SourceRef:{Entity:table}},Property:name}});
const projection=(table,name,isMeasure=false)=>({field:field(table,name,isMeasure),queryRef:`${table}.${name}`,nativeQueryRef:name});
let z=0;
function visual(page,id,type,title,x,y,width,height,roles={},objects={}){
 const visual={visualType:type,objects,visualContainerObjects:{title:[{properties:{show:lit(!!title),text:lit(title),fontSize:lit(12),fontColor:fill('#18243B')}}],background:[{properties:{show:lit(true),color:fill('#FFFFFF'),transparency:lit(0)}}],border:[{properties:{show:lit(false)}}]}};
 if(Object.keys(roles).length)visual.query={queryState:Object.fromEntries(Object.entries(roles).map(([role,fields])=>[role,{projections:fields}]))};
 write(`${report}/definition/pages/${page}/visuals/${id}/visual.json`,{$schema:schema('visualContainer','2.3.0'),name:id,position:{x,y,width,height,z:z++,tabOrder:z},visual});
}
function text(page,id,title,subtitle,color){visual(page,id,'textbox','',24,16,1392,52,{}, {general:[{properties:{paragraphs:[{textRuns:[{value:title,textStyle:{fontFamily:'Segoe UI Semibold',fontSize:'24pt',color}}]},{textRuns:[{value:subtitle,textStyle:{fontFamily:'Segoe UI',fontSize:'10pt',color:'#64748B'}}]}]}}]})}
function slicer(page,id,table,column,title,x,width,between=false){visual(page,id,'slicer',title,x,82,width,82,{Values:[projection(table,column)]},{data:[{properties:{mode:lit(between?'Between':'Dropdown')}}],selection:[{properties:{singleSelect:lit(false)}}]})}
function card(page,id,table,m,x,width){visual(page,id,'card',m,x,182,width,100,{Values:[projection(table,m,true)]},{labels:[{properties:{fontSize:lit(26),color:fill('#18243B'),labelDisplayUnits:lit(0)}}],categoryLabels:[{properties:{show:lit(false)}}]})}
function chart(page,id,table,column,m,title,x,y,width=448,height=248,line=false,color='#2563EB'){
 visual(page,id,line?'lineChart':'clusteredBarChart',title,x,y,width,height,{Category:[projection(table,column)],Y:[projection(table,m,true)]},{dataPoint:[{properties:{defaultColor:fill(color)}}],legend:[{properties:{show:lit(false)}}],categoryAxis:[{properties:{fontSize:lit(10)}}],valueAxis:[{properties:{fontSize:lit(10)}}]});
 // Especificar orden: cronológico para fechas, descendente por importe/cantidad para barras.
 const p=`${report}/definition/pages/${page}/visuals/${id}/visual.json`;const o=JSON.parse(fs.readFileSync(path.join(root,p),'utf8'));
 o.visual.query.sortDefinition={sort:[{field:field(table,line?column:m,!line),direction:line?'Ascending':'Descending'}]};write(p,o);
}
for(const [name,displayName] of [['ventas','Ventas'],['inventario','Inventario']])write(`${report}/definition/pages/${name}/page.json`,{$schema:schema('page','2.0.0'),name,displayName,displayOption:name==='ventas'?'FitToWidth':'FitToPage',width:1440,height:name==='ventas'?1180:860,objects:{background:[{properties:{color:fill('#F3F6FA'),transparency:lit(0)}}]}});
text('ventas','titulo_ventas','BIKESTORES | Ventas','Importes netos, unidades y órdenes. Filtra por cliente, marca, fechas y estado.','#2563EB');
slicer('ventas','filtro_cliente','Ventas','Cliente','Cliente',24,400);
slicer('ventas','filtro_marca','Ventas','Marca','Marca',440,250);
slicer('ventas','filtro_fecha','Ventas','FechaOrden','Fecha de orden: inicio y fin',706,420,true);
slicer('ventas','filtro_estado','Ventas','Estado','Estado',1142,274);
['Ventas netas','Unidades vendidas','Descuentos','Ordenes','Ventas brutas','Lineas'].forEach((m,i)=>card('ventas',`kpi_ventas_${i}`,'Ventas',m,24+i*234,222));
[['Categoria','Ventas por categoría'],['Tienda','Ventas por tienda'],['Empleado','Ventas por empleado'],['Producto','Ventas por producto'],['Cliente','Ventas por cliente'],['FechaOrden','Ventas por fecha de orden']].forEach(([col,title],i)=>chart('ventas',`grafico_ventas_${i}`,'Ventas',col,'Ventas netas',title,24+(i%3)*472,302+Math.floor(i/3)*270,448,248,i===5));

text('inventario','titulo_inventario','BIKESTORES | Inventario','Última captura publicada en el DW. No se suman existencias de días diferentes.','#0D9488');
slicer('inventario','filtro_tienda','Inventario','Tienda','Sucursal',24,448);
slicer('inventario','filtro_categoria','Inventario','Categoria','Categoría',496,448);
slicer('inventario','filtro_marca_inventario','Inventario','Marca','Marca',968,448);
['Unidades en inventario','Productos con stock','Tiendas con stock','Fecha de captura'].forEach((m,i)=>card('inventario',`kpi_inventario_${i}`,'Inventario',m,24+i*354,330));
[['Categoria','Existencias por categoría'],['Marca','Existencias por marca'],['Tienda','Existencias por sucursal']].forEach(([col,title],i)=>chart('inventario',`grafico_inventario_${i}`,'Inventario',col,'Unidades en inventario',title,24+i*472,302,448,240,false,'#0D9488'));
visual('inventario','detalle_inventario','tableEx','Detalle de existencias por producto y sucursal',24,562,1392,260,{Values:[...['Tienda','Producto','Marca','Categoria'].map(n=>projection('Inventario',n)),projection('Inventario','Unidades en inventario',true)]},{grid:[{properties:{rowPadding:lit(5)}}],columnHeaders:[{properties:{fontSize:lit(11)}}],values:[{properties:{fontSize:lit(10)}}]});
visual('ventas','detalle_ventas','tableEx','Detalle: importes y unidades por producto, cliente, tienda, empleado y categoría',24,842,1392,310,{Values:[...['Producto','Cliente','Tienda','Empleado','Categoria'].map(n=>projection('Ventas',n)),...['Ventas netas','Unidades vendidas','Ordenes'].map(n=>projection('Ventas',n,true))]},{grid:[{properties:{rowPadding:lit(5)}}],columnHeaders:[{properties:{fontSize:lit(11)}}],values:[{properties:{fontSize:lit(10)}}]});
for(let i=0;i<6;i++){const f=path.join(root,report,'definition/pages/ventas/visuals',`grafico_ventas_${i}`,'visual.json');const v=JSON.parse(fs.readFileSync(f,'utf8'));v.visual.query.queryState.Tooltips={projections:[projection('Ventas','Unidades vendidas',true),projection('Ventas','Ordenes',true)]};write(path.relative(root,f),v);}
const k=path.join(root,report,'definition/pages/inventario/visuals/kpi_inventario_0/visual.json');const kv=JSON.parse(fs.readFileSync(k,'utf8'));kv.visual.query.queryState.Values.projections=[projection('Inventario','Existencias visibles',true)];write(path.relative(root,k),kv);
console.log('Proyecto Power BI generado: BikeStores.pbip, dos dashboards y conexión DirectQuery sin credenciales.');
