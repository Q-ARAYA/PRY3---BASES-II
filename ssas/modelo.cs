// Modelo multidimensional AMO. No guarda credenciales ni modifica el DW.
using System;
using System.Data;
using System.Data.OleDb;
using System.Data.SqlClient;
using System.Collections.Generic;
using Microsoft.AnalysisServices;

public static class CuboBikeStores {
    const string DS="BikeStoresDW", DSV="ModeloDW";
    public const string Identidad="PRY3.BikeStoresOLAP.v1";
    static Database db;
    static DataSet esquema;

    static void Tabla(SqlConnection sql,string nombre,string consulta,string clave) {
        var t=new DataTable(nombre);
        using(var a=new SqlDataAdapter("SELECT TOP(0) * FROM ("+consulta+") AS Datos",sql)) a.FillSchema(t,SchemaType.Source);
        t.ExtendedProperties["QueryDefinition"]=consulta;
        t.ExtendedProperties["DbTableName"]=nombre;
        t.ExtendedProperties["FriendlyName"]=nombre;
        t.PrimaryKey=new DataColumn[]{t.Columns[clave]};
        esquema.Tables.Add(t);
    }
    static DataItem Col(string tabla,string columna) {
        var c=esquema.Tables[tabla].Columns[columna];
        OleDbType tipo=OleDbTypeConverter.GetRestrictedOleDbType(c.DataType);
        var item=new DataItem(tabla,columna,tipo);
        if(c.DataType==typeof(string))item.DataSize=c.MaxLength>0?c.MaxLength:512;
        return item;
    }
    static Dimension Dimension(string id,string tabla,string key,string nombre) {
        var d=db.Dimensions.Add(id,id);d.Source=new DataSourceViewBinding(DSV);
        d.StorageMode=DimensionStorageMode.Molap; d.ErrorConfiguration=new ErrorConfiguration {KeyNotFound=ErrorOption.ReportAndStop,KeyErrorLimit=0,KeyErrorLimitAction=KeyErrorLimitAction.StopProcessing};
        var a=d.Attributes.Add(id,id);a.Usage=AttributeUsage.Key;
        a.KeyColumns.Add(Col(tabla,key));a.NameColumn=Col(tabla,nombre);
        return d;
    }
    static DimensionAttribute Atributo(Dimension d,string id,string tabla,string key,string nombre) {
        var a=d.Attributes.Add(id,id);a.KeyColumns.Add(Col(tabla,key));if(esquema.Tables[tabla].Columns[nombre].DataType==typeof(string))a.NameColumn=Col(tabla,nombre);
        d.Attributes[d.ID].AttributeRelationships.Add(id);return a;
    }
    static void Jerarquia(Dimension d,string nombre,params string[] atributos) {
        var h=d.Hierarchies.Add(nombre,nombre);
        foreach(string a in atributos)h.Levels.Add(a,a).SourceAttributeID=a;
    }
    static void Relacion(string padre,string pk,string hijo,string fk) {
        esquema.Relations.Add(padre+"_"+hijo+"_"+fk,esquema.Tables[padre].Columns[pk],esquema.Tables[hijo].Columns[fk],false);
    }
    static void DimensionGrupo(MeasureGroup g,string dimension,string columna,bool nullable=false) {
        var cd=g.Parent.Dimensions[dimension];
        var rel=new RegularMeasureGroupDimension(cd.ID);g.Dimensions.Add(rel);
        var a=rel.Attributes.Add(cd.DimensionID);a.Type=MeasureGroupAttributeType.Granularity;
        var item=Col("FactVenta",columna);item.NullProcessing=nullable?NullProcessing.UnknownMember:NullProcessing.Error;
        a.KeyColumns.Add(item);
    }
    static MeasureGroup Grupo(Cube cube,string id) {
        var g=cube.MeasureGroups.Add(id,id);g.StorageMode=StorageMode.Molap;
        g.ProcessingMode=ProcessingMode.Regular;g.Type=MeasureGroupType.Sales;
        DimensionGrupo(g,"Producto","ProductoKey");DimensionGrupo(g,"Cliente","ClienteKey");
        DimensionGrupo(g,"Tienda","TiendaKey");DimensionGrupo(g,"Empleado","EmpleadoKey");DimensionGrupo(g,"Orden","OrdenKey");
        DimensionGrupo(g,"Fecha Orden","FechaOrdenKey");DimensionGrupo(g,"Fecha Requerida","FechaRequeridaKey");DimensionGrupo(g,"Fecha Envio","FechaEnvioKey",true);
        var p=g.Partitions.Add(id+"_Completa",id+"_Completa");p.StorageMode=StorageMode.Molap;
        p.Source=new QueryBinding(DS,"SELECT VentaKey,OrdenKey,NumeroLinea,ProductoKey,ClienteKey,EmpleadoKey,TiendaKey,FechaOrdenKey,FechaRequeridaKey,FechaEnvioKey,Cantidad,ImporteBruto,ImporteDescuento,ImporteNeto FROM dw.FactVenta");
        return g;
    }
    static void Medida(MeasureGroup g,string nombre,string columna,AggregationFunction agregacion,bool dinero=false) {
        var m=g.Measures.Add(nombre,nombre);m.Source=Col("FactVenta",columna);m.AggregateFunction=agregacion;
        if(dinero)m.Source.DataType=OleDbType.Currency;else if(agregacion==AggregationFunction.Sum)m.Source.DataType=OleDbType.BigInt;
        m.DataType=dinero?MeasureDataType.Currency:MeasureDataType.BigInt;m.FormatString=dinero?"#,##0.0000":"#,##0";
    }

    public static Database Crear(SqlConnection sql,string servidorSql) {
        db=new Database("BikeStoresOLAP","BikeStoresOLAP");db.CompatibilityLevel=1100;db.Language=3082;
        db.Description="Cubo de ventas del Proyecto 3. Datos procedentes de BikeStoresDW_IntegralSSIS en Linux.";
        db.Annotations.Add("Proyecto",Identidad);
        var ds=new RelationalDataSource(DS,DS);
        var cs=new OleDbConnectionStringBuilder();cs.Provider="MSOLEDBSQL";cs["Data Source"]=servidorSql;cs["Initial Catalog"]="BikeStoresDW_IntegralSSIS";
        cs["User ID"]="bikestores_ssas";cs["Use Encryption for Data"]=true;cs["Trust Server Certificate"]=true;
        ds.ConnectionString=cs.ConnectionString;ds.ImpersonationInfo=new ImpersonationInfo(ImpersonationMode.ImpersonateServiceAccount);db.DataSources.Add(ds);
        esquema=new DataSet(DSV);esquema.Locale=System.Globalization.CultureInfo.InvariantCulture;
        Tabla(sql,"DimFecha","SELECT FechaKey,Fecha,Anio,Mes,NombreMes,Anio*100+Mes AS AnioMes,CONVERT(nvarchar(10),Fecha,23) AS FechaNombre FROM dw.DimFecha","FechaKey");
        Tabla(sql,"DimCliente","SELECT ClienteKey,ClienteID,NombreCompleto,EsActual FROM dw.DimCliente","ClienteKey");
        Tabla(sql,"DimProducto","SELECT ProductoKey,ProductoID,NombreProducto,Marca,Categoria,EsActual FROM dw.DimProducto","ProductoKey");
        Tabla(sql,"DimTienda","SELECT TiendaKey,TiendaID,NombreTienda FROM dw.DimTienda","TiendaKey");
        Tabla(sql,"DimEmpleado","SELECT EmpleadoKey,EmpleadoID,NombreCompleto FROM dw.DimEmpleado","EmpleadoKey");
        Tabla(sql,"DimOrden","SELECT OrdenKey,OrdenID,CONVERT(nvarchar(20),OrdenID) AS OrdenNombre,EstadoCodigo,Estado FROM dw.DimOrden","OrdenKey");
        Tabla(sql,"FactVenta","SELECT VentaKey,OrdenKey,NumeroLinea,ProductoKey,ClienteKey,EmpleadoKey,TiendaKey,FechaOrdenKey,FechaRequeridaKey,FechaEnvioKey,Cantidad,ImporteBruto,ImporteDescuento,ImporteNeto FROM dw.FactVenta","VentaKey");
        foreach(string[] r in new[]{new[]{"DimProducto","ProductoKey"},new[]{"DimCliente","ClienteKey"},new[]{"DimTienda","TiendaKey"},new[]{"DimEmpleado","EmpleadoKey"},new[]{"DimOrden","OrdenKey"}})Relacion(r[0],r[1],"FactVenta",r[1]);
        foreach(string fk in new[]{"FechaOrdenKey","FechaRequeridaKey","FechaEnvioKey"})Relacion("DimFecha","FechaKey","FactVenta",fk);
        var vista=new DataSourceView(DSV,DSV);vista.DataSourceID=DS;vista.Schema=esquema;db.DataSourceViews.Add(vista);

        var fecha=Dimension("Fecha","DimFecha","FechaKey","FechaNombre");fecha.Type=DimensionType.Time;
        fecha.UnknownMember=UnknownMemberBehavior.Visible;fecha.UnknownMemberName="Sin fecha";
        fecha.Attributes["Fecha"].Type=AttributeType.Date;fecha.Attributes["Fecha"].OrderBy=OrderBy.Key;
        Atributo(fecha,"Anio","DimFecha","Anio","Anio").Type=AttributeType.Years;
        Atributo(fecha,"Mes","DimFecha","AnioMes","NombreMes").Type=AttributeType.Months;
        fecha.Attributes["Mes"].OrderBy=OrderBy.Key;fecha.Attributes["Anio"].OrderBy=OrderBy.Key;fecha.Attributes["Mes"].AttributeRelationships.Add("Anio");
        Jerarquia(fecha,"Calendario","Anio","Mes","Fecha");
        var cliente=Dimension("Cliente","DimCliente","ClienteKey","NombreCompleto");
        Atributo(cliente,"Cliente ID","DimCliente","ClienteID","ClienteID");Atributo(cliente,"Version actual","DimCliente","EsActual","EsActual");
        var producto=Dimension("Producto","DimProducto","ProductoKey","NombreProducto");
        Atributo(producto,"Producto ID","DimProducto","ProductoID","ProductoID");
        Atributo(producto,"Marca","DimProducto","Marca","Marca");Atributo(producto,"Categoria","DimProducto","Categoria","Categoria");
        Atributo(producto,"Version actual","DimProducto","EsActual","EsActual");
        Jerarquia(producto,"Por categoria","Categoria","Producto");Jerarquia(producto,"Por marca","Marca","Producto");
        Dimension("Tienda","DimTienda","TiendaKey","NombreTienda");
        Dimension("Empleado","DimEmpleado","EmpleadoKey","NombreCompleto");
        var orden=Dimension("Orden","DimOrden","OrdenKey","OrdenNombre");
        Atributo(orden,"Estado","DimOrden","EstadoCodigo","Estado");

        var cube=db.Cubes.Add("Ventas","Ventas");cube.Source=new DataSourceViewBinding(DSV);cube.StorageMode=StorageMode.Molap;
        foreach(string d in new[]{"Cliente","Producto","Tienda","Empleado","Orden"})cube.Dimensions.Add(d);
        foreach(string rol in new[]{"Fecha Orden","Fecha Requerida","Fecha Envio"})cube.Dimensions.Add("Fecha",rol,rol);
        cube.DefaultMeasure="[Measures].[Ventas Netas]"; cube.ErrorConfiguration=new ErrorConfiguration {KeyNotFound=ErrorOption.ReportAndStop,KeyErrorLimit=0,KeyErrorLimitAction=KeyErrorLimitAction.StopProcessing};
        var ventas=Grupo(cube,"Ventas");
        Medida(ventas,"Unidades Vendidas","Cantidad",AggregationFunction.Sum);
        Medida(ventas,"Ventas Brutas","ImporteBruto",AggregationFunction.Sum,true);
        Medida(ventas,"Descuentos","ImporteDescuento",AggregationFunction.Sum,true);
        Medida(ventas,"Ventas Netas","ImporteNeto",AggregationFunction.Sum,true);
        Medida(ventas,"Lineas Venta","VentaKey",AggregationFunction.Count);
        // DistinctCount requiere su propio grupo. No confundir líneas con órdenes/facturas.
        var ordenes=Grupo(cube,"Ordenes distintas");Medida(ordenes,"Ordenes","OrdenKey",AggregationFunction.DistinctCount);
        var script=cube.MdxScripts.Add("Calculos","Calculos");script.Commands.Add(new Command("CALCULATE;"));
        cube.Description="Unidades, ventas y descuentos por producto, cliente, tienda, empleado, orden y tres roles de fecha. Ordenes es el equivalente operativo de facturas de BikeStores.";
        return db;
    }
}
